import os
import subprocess
import tempfile
import unittest
from pathlib import Path

OPS_DIR = Path(__file__).resolve().parents[1]


class ShellScriptTests(unittest.TestCase):
    def test_shell_scripts_have_valid_bash_syntax(self):
        for name in ("health-check.sh", "service-port-check.sh"):
            with self.subTest(script=name):
                result = subprocess.run(
                    ["bash", "-n", str(OPS_DIR / name)],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertEqual(result.returncode, 0, result.stderr)

    def test_service_and_port_checks_pass_with_stubbed_system_tools(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            bin_dir = Path(temp_dir)
            stubs = {
                "systemctl": "#!/bin/sh\n[ \"$1\" = is-active ] && [ \"$3\" = nginx ]\n",
                "pgrep": "#!/bin/sh\nfor arg do last=\"$arg\"; done\n[ \"$last\" = node ]\n",
                "ss": "#!/bin/sh\ncase \"$*\" in *\"sport = :80\"*) echo 'LISTEN 0 128 0.0.0.0:80 0.0.0.0:*';; esac\n",
            }
            for name, content in stubs.items():
                path = bin_dir / name
                path.write_text(content, encoding="utf-8")
                path.chmod(0o755)

            env = os.environ.copy()
            env["PATH"] = f"{bin_dir}:/usr/bin:/bin"
            result = subprocess.run(
                [
                    "bash",
                    str(OPS_DIR / "service-port-check.sh"),
                    "--service",
                    "nginx",
                    "--process",
                    "node",
                    "--port",
                    "80",
                ],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("[PASS] systemd service 'nginx' is active", result.stdout)
        self.assertIn("[PASS] process 'node' exists", result.stdout)
        self.assertIn("[PASS] TCP port 80 is listening locally", result.stdout)

    def test_service_and_port_checks_report_missing_targets(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            bin_dir = Path(temp_dir)
            (bin_dir / "systemctl").write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            (bin_dir / "pgrep").write_text("#!/bin/sh\nexit 1\n", encoding="utf-8")
            (bin_dir / "ss").write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            for path in bin_dir.iterdir():
                path.chmod(0o755)
            env = os.environ.copy()
            env["PATH"] = f"{bin_dir}:/usr/bin:/bin"
            result = subprocess.run(
                [
                    "bash",
                    str(OPS_DIR / "service-port-check.sh"),
                    "--process",
                    "missing-process",
                    "--port",
                    "8080",
                ],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
        self.assertEqual(result.returncode, 1)
        self.assertIn("[FAIL] process 'missing-process' not found", result.stdout)
        self.assertIn("[FAIL] TCP port 8080 is not listening locally", result.stdout)


if __name__ == "__main__":
    unittest.main()
