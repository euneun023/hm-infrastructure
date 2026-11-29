import gzip
import importlib.util
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "nginx-log-report.py"
SPEC = importlib.util.spec_from_file_location("nginx_log_report", SCRIPT)
REPORT = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(REPORT)


def access_line(ip, status, request, user_agent):
    return (
        f'{ip} - - [29/Nov/2026:21:55:01 +0900] "{request}" '
        f'{status} 123 "-" "{user_agent}"'
    )


class NginxLogReportTests(unittest.TestCase):
    def test_analyzes_status_ip_path_and_user_agent_categories(self):
        lines = [
            access_line("203.0.113.25", 200, "GET /api/items HTTP/1.1", "python-requests/2.31"),
            access_line("203.0.113.25", 429, "GET /api/items?page=2 HTTP/1.1", "python-requests/2.31"),
            access_line("192.0.2.10", 404, "GET /wp-login.php HTTP/1.1", "Mozilla/5.0"),
            access_line("198.51.100.20", 200, "GET /robots.txt HTTP/1.1", "Googlebot"),
            "INVALID LOG FORMAT",
        ]
        with tempfile.TemporaryDirectory() as temp_dir:
            log = Path(temp_dir) / "access.log"
            log.write_text("\n".join(lines) + "\n", encoding="utf-8")
            result = REPORT.analyze_log(log)

        self.assertEqual(result["total_requests"], 4)
        self.assertEqual(result["unparsed_lines"], 1)
        self.assertEqual(result["status_counts"]["200"], 2)
        self.assertEqual(result["status_counts"]["429"], 1)
        self.assertEqual(result["rate_limited_ips"]["203.0.113.25"], 1)
        self.assertEqual(result["path_counts"]["/api/items"], 2)
        self.assertEqual(result["classification_counts"]["script-client"], 2)
        self.assertEqual(result["classification_counts"]["declared-search-crawler"], 1)
        self.assertEqual(result["classification_counts"]["other"], 1)

    def test_reads_gzip_logs(self):
        line = access_line("203.0.113.25", 200, "GET / HTTP/1.1", "Mozilla/5.0")
        with tempfile.TemporaryDirectory() as temp_dir:
            log = Path(temp_dir) / "access.log.1.gz"
            with gzip.open(log, "wt", encoding="utf-8") as handle:
                handle.write(line + "\n")
            result = REPORT.analyze_log(log)
        self.assertEqual(result["total_requests"], 1)
        self.assertEqual(result["path_counts"]["/"], 1)

    def test_empty_log_is_a_valid_zero_request_report(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            log = Path(temp_dir) / "empty.log"
            log.write_text("", encoding="utf-8")
            result = REPORT.analyze_log(log)
            rendered = REPORT.render_report(log, result, 10)
        self.assertEqual(result["total_requests"], 0)
        self.assertEqual(result["unparsed_lines"], 0)
        self.assertIn("Total requests: 0", rendered)
        self.assertIn("No matching events", rendered)

    def test_query_string_is_removed_from_path_aggregation(self):
        self.assertEqual(
            REPORT.parse_request_path("GET /items?q=example&page=2 HTTP/1.1"),
            "/items",
        )

    def test_user_agent_classification_is_explicitly_text_based(self):
        self.assertEqual(REPORT.classify_user_agent("Googlebot"), "declared-search-crawler")
        self.assertEqual(REPORT.classify_user_agent("python-requests/2.31"), "script-client")
        self.assertEqual(REPORT.classify_user_agent("Mozilla/5.0"), "other")


if __name__ == "__main__":
    unittest.main()
