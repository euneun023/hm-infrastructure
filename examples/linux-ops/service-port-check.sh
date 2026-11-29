#!/usr/bin/env bash
# Read-only checks for systemd units, process names, and local listening TCP ports.
set -Eeuo pipefail
export LC_ALL=C

services=()
processes=()
ports=()

usage() {
  cat <<'USAGE'
Usage: service-port-check.sh [--service UNIT]... [--process NAME]... [--port PORT]...

At least one check target is required. Options can be repeated.
Examples:
  service-port-check.sh --service nginx --process node --port 80 --port 443 --port 8080
  service-port-check.sh --service ssh --port 22

All checks are read-only. The script does not start, stop, restart, or kill anything.
USAGE
}

while (($#)); do
  case "$1" in
    --service)
      [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --service requires a unit name" >&2; exit 2; }
      services+=("$2")
      shift 2
      ;;
    --process)
      [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --process requires a process name" >&2; exit 2; }
      processes+=("$2")
      shift 2
      ;;
    --port)
      [[ $# -ge 2 && "$2" =~ ^[0-9]{1,5}$ ]] || { echo "ERROR: --port requires an integer from 1 to 65535" >&2; exit 2; }
      (( 10#$2 >= 1 && 10#$2 <= 65535 )) || { echo "ERROR: port must be from 1 to 65535" >&2; exit 2; }
      ports+=("$2")
      shift 2
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if ((${#services[@]} + ${#processes[@]} + ${#ports[@]} == 0)); then
  usage >&2
  exit 2
fi

failures=0
errors=0

pass() { printf '[PASS] %s\n' "$1"; }
fail() { printf '[FAIL] %s\n' "$1"; failures=$((failures + 1)); }
error() { printf '[ERROR] %s\n' "$1"; errors=$((errors + 1)); }

printf '%s\n' '======================================================='
printf '%s\n' 'HM LINUX SERVICE / PORT CHECK (READ-ONLY)'
printf '%s\n' '======================================================='
printf 'Generated: %s\n' "$(date --iso-8601=seconds 2>/dev/null || date)"
printf 'Host:      %s\n\n' "$(hostname 2>/dev/null || printf 'unknown')"

for unit in "${services[@]}"; do
  if ! command -v systemctl >/dev/null 2>&1; then
    error "systemctl unavailable; cannot inspect service '$unit'"
  elif systemctl is-active --quiet "$unit"; then
    pass "systemd service '$unit' is active"
  else
    fail "systemd service '$unit' is not active"
  fi
done

for name in "${processes[@]}"; do
  if ! command -v pgrep >/dev/null 2>&1; then
    error "pgrep unavailable; cannot inspect process '$name'"
  elif pgrep -x -- "$name" >/dev/null 2>&1; then
    pass "process '$name' exists"
  else
    fail "process '$name' not found"
  fi
done

for port in "${ports[@]}"; do
  if ! command -v ss >/dev/null 2>&1; then
    error "ss unavailable; cannot inspect TCP port $port (install iproute2)"
  elif ss -H -ltn "sport = :$port" 2>/dev/null | grep -q .; then
    pass "TCP port $port is listening locally"
  else
    fail "TCP port $port is not listening locally"
  fi
done

printf '\nFailures: %d | Collection errors: %d\n' "$failures" "$errors"
if (( errors > 0 )); then
  exit 2
elif (( failures > 0 )); then
  exit 1
fi
exit 0
