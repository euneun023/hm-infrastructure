#!/usr/bin/env bash
# Offline test of deploy.sh with mocked pm2/curl. No network, no real processes.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export PATH="$here/test-bin:$PATH" MOCK_LOG="$tmp/pm2.log" MOCK_STATE="$tmp/state" APP_BASE="$tmp/app"
export INSTALL_CMD=true HEALTH_TRIES=3 HEALTH_INTERVAL=0
mkdir -p "$MOCK_STATE" "$tmp/src"; echo v1 > "$tmp/src/VERSION"
pass=0; fail=0
check() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

RELEASE_ID=r1 SRC_DIR="$tmp/src" "$here/deploy.sh" >/dev/null
check "first deploy serves r1" '[[ "$(basename "$(readlink -f "$APP_BASE/current")")" == r1 ]]'

echo v2 > "$tmp/src/VERSION"
RELEASE_ID=r2 SRC_DIR="$tmp/src" "$here/deploy.sh" >/dev/null
check "healthy deploy switches to r2" '[[ "$(cat "$APP_BASE/current/VERSION")" == v2 ]]'

touch "$tmp/src/BROKEN"
set +e; RELEASE_ID=r3 SRC_DIR="$tmp/src" "$here/deploy.sh" > "$tmp/out3"; rc=$?; set -e
check "unhealthy deploy exits non-zero" '[[ $rc -eq 1 ]]'
check "unhealthy deploy rolls back to r2" '[[ "$(basename "$(readlink -f "$APP_BASE/current")")" == r2 ]]'
check "rollback reloaded pm2" '[[ "$(basename "$(cat "$MOCK_STATE/serving")")" == r2 ]]'

set +e; RELEASE_ID=r2 SRC_DIR="$tmp/src" "$here/deploy.sh" >/dev/null 2>&1; rc=$?; set -e
check "existing release id is never overwritten" '[[ $rc -eq 2 ]]'

echo "passed=$pass failed=$fail"; [[ $fail -eq 0 ]]
