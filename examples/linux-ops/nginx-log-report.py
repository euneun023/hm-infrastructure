#!/usr/bin/env python3
"""Create a read-only summary of Nginx combined access logs (plain or gzip)."""

from __future__ import annotations

import argparse
import gzip
import re
import sys
from collections import Counter
from datetime import datetime
from pathlib import Path
from urllib.parse import urlsplit

LOG_PATTERN = re.compile(
    r'^(?P<ip>\S+)\s+\S+\s+\S+\s+'
    r'\[(?P<time>[^\]]+)\]\s+'
    r'"(?P<request>[^"]*)"\s+'
    r'(?P<status>\d{3})\s+'
    r'(?P<size>\S+)\s+'
    r'"(?P<referer>[^"]*)"'
    r'\s+"(?P<ua>[^"]*)"$'
)

SEARCH_CRAWLERS = (
    "googlebot",
    "bingbot",
    "yandexbot",
    "duckduckbot",
    "baiduspider",
    "applebot",
)
SCRIPT_CLIENTS = (
    "python-requests",
    "curl/",
    "wget/",
    "go-http-client",
    "okhttp",
    "axios/",
    "scrapy",
    "libwww-perl",
)


def classify_user_agent(user_agent: str) -> str:
    """Classify the declared User-Agent only; this does not verify identity."""
    normalized = user_agent.lower()
    if any(token in normalized for token in SEARCH_CRAWLERS):
        return "declared-search-crawler"
    if any(token in normalized for token in SCRIPT_CLIENTS):
        return "script-client"
    return "other"


def parse_request_path(request: str) -> str:
    parts = request.split()
    if len(parts) < 2:
        return "<unknown>"
    target = parts[1]
    if target == "*":
        return target
    try:
        return urlsplit(target).path or "/"
    except ValueError:
        return "<invalid>"


def open_log(path: Path):
    if path.suffix.lower() == ".gz":
        return gzip.open(path, "rt", encoding="utf-8", errors="replace")
    return path.open("rt", encoding="utf-8", errors="replace")


def analyze_log(path: Path) -> dict:
    status_counts: Counter[str] = Counter()
    ip_counts: Counter[str] = Counter()
    rate_limited_ips: Counter[str] = Counter()
    path_counts: Counter[str] = Counter()
    user_agent_counts: Counter[str] = Counter()
    classification_counts: Counter[str] = Counter()
    total_requests = 0
    unparsed_lines = 0

    with open_log(path) as handle:
        for raw_line in handle:
            line = raw_line.rstrip("\r\n")
            if not line:
                continue
            match = LOG_PATTERN.match(line)
            if not match:
                unparsed_lines += 1
                continue

            record = match.groupdict()
            total_requests += 1
            status = record["status"]
            ip = record["ip"]
            user_agent = record["ua"] or "(empty)"

            status_counts[status] += 1
            ip_counts[ip] += 1
            path_counts[parse_request_path(record["request"])] += 1
            user_agent_counts[user_agent] += 1
            classification_counts[classify_user_agent(user_agent)] += 1
            if status == "429":
                rate_limited_ips[ip] += 1

    return {
        "total_requests": total_requests,
        "unparsed_lines": unparsed_lines,
        "status_counts": status_counts,
        "ip_counts": ip_counts,
        "rate_limited_ips": rate_limited_ips,
        "path_counts": path_counts,
        "user_agent_counts": user_agent_counts,
        "classification_counts": classification_counts,
    }


def format_counter(counter: Counter, limit: int) -> list[str]:
    if not counter:
        return ["No matching events"]
    return [f"{key}: {value}" for key, value in counter.most_common(limit)]


def render_report(path: Path, result: dict, limit: int) -> str:
    generated = datetime.now().astimezone().isoformat(timespec="seconds")
    lines = [
        "=======================================================",
        "HM NGINX ACCESS LOG ANALYSIS",
        "=======================================================",
        f"Generated: {generated}",
        f"Source: {path}",
        "",
        "[SUMMARY]",
        f"Total requests: {result['total_requests']}",
        f"Unparsed lines: {result['unparsed_lines']}",
        "",
        "[HTTP STATUS]",
    ]
    lines.extend(format_counter(result["status_counts"], limit))
    lines.extend(["", "[TOP IP ADDRESSES]"])
    lines.extend(format_counter(result["ip_counts"], limit))
    lines.extend(["", "[RATE LIMIT - HTTP 429]"])
    lines.extend(format_counter(result["rate_limited_ips"], limit))
    lines.extend(["", "[USER AGENT CLASSIFICATION]"])
    lines.extend(format_counter(result["classification_counts"], limit))
    lines.extend(
        [
            "",
            "[USER AGENT DETAILS]",
            "Classification is based on User-Agent text only.",
            "It does not verify crawler identity or malicious intent.",
        ]
    )
    lines.extend(format_counter(result["user_agent_counts"], limit))
    lines.extend(["", "[TOP REQUEST PATHS]"])
    lines.extend(format_counter(result["path_counts"], limit))
    lines.extend(["", "======================================================="])
    return "\n".join(lines) + "\n"


def next_report_path(out_dir: Path) -> Path:
    timestamp = datetime.now().astimezone().strftime("%Y%m%d-%H%M%S")
    candidate = out_dir / f"report-{timestamp}.txt"
    suffix = 1
    while candidate.exists():
        candidate = out_dir / f"report-{timestamp}-{suffix:02d}.txt"
        suffix += 1
    return candidate


def positive_int(value: str) -> int:
    parsed = int(value)
    if parsed < 1:
        raise argparse.ArgumentTypeError("must be at least 1")
    return parsed


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Summarize Nginx combined access logs without changing the source log."
    )
    parser.add_argument("--log", required=True, help="access log path (.gz is supported)")
    parser.add_argument("--out-dir", default="reports", help="report output directory (default: reports)")
    parser.add_argument("--top", type=positive_int, default=10, help="number of top entries per section (default: 10)")
    parser.add_argument("--stdout-only", action="store_true", help="print the report without writing a file")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    log_path = Path(args.log).expanduser()
    if not log_path.is_file():
        print(f"ERROR: Log file not found: {log_path}", file=sys.stderr)
        return 2

    try:
        result = analyze_log(log_path)
        report = render_report(log_path, result, args.top)
        print(report, end="")
        if not args.stdout_only:
            out_dir = Path(args.out_dir).expanduser()
            out_dir.mkdir(parents=True, exist_ok=True)
            report_path = next_report_path(out_dir)
            report_path.write_text(report, encoding="utf-8")
            print(f"Report saved: {report_path}")
    except (OSError, EOFError) as exc:
        print(f"ERROR: Could not analyze log: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
