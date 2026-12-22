#!/usr/bin/env bash
# Release-directory deploy with health-gated switch and automatic rollback (별도 설계 예제, 운영 미적용).
#
# 2026-11-27 이전 운영 방식(현재 방식은 docs/operations.md 참고): 파일을 앱 디렉터리에 직접 덮어쓰고 `pm2 delete && pm2 start` 후
# 헬스체크 결과와 관계없이 성공으로 끝남 → 실패한 배포가 성공으로 보이고, 이전 버전으로 즉시 돌아갈 경로가 없음.
#
# 이 스크립트:
#   releases/<id>/ 에 새 버전 배치 → 의존성 설치 → current 심볼릭 링크 전환 → pm2 reload
#   → /health 가 N회 안에 200이 아니면 이전 릴리스로 링크를 되돌리고 reload, 종료 코드 1
#
# 사용: APP_BASE=/srv/app RELEASE_ID=$(git rev-parse --short HEAD) SRC_DIR=./build ./deploy.sh
set -euo pipefail

APP_BASE="${APP_BASE:?APP_BASE required}"
RELEASE_ID="${RELEASE_ID:?RELEASE_ID required}"
SRC_DIR="${SRC_DIR:?SRC_DIR required}"
APP_NAME="${APP_NAME:-app}"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:3000/health}"
HEALTH_TRIES="${HEALTH_TRIES:-20}"
HEALTH_INTERVAL="${HEALTH_INTERVAL:-1}"
KEEP_RELEASES="${KEEP_RELEASES:-5}"
INSTALL_CMD="${INSTALL_CMD:-npm ci --omit=dev}"

releases="$APP_BASE/releases"
current="$APP_BASE/current"
shared="$APP_BASE/shared"
new="$releases/$RELEASE_ID"

log() { printf '[deploy] %s\n' "$*"; }

healthy() {
  local i code
  for ((i = 1; i <= HEALTH_TRIES; i++)); do
    code="$(curl -s -o /dev/null -m 5 -w '%{http_code}' "$HEALTH_URL" || true)"
    [[ "$code" == "200" ]] && return 0
    sleep "$HEALTH_INTERVAL"
  done
  return 1
}

switch_to() {  # atomic symlink swap
  ln -sfn "$1" "$current.tmp"
  mv -Tf "$current.tmp" "$current"
}

[[ -e "$new" ]] && { log "release $RELEASE_ID already exists; refusing to overwrite"; exit 2; }
mkdir -p "$releases" "$shared"
previous="$(readlink -f "$current" 2>/dev/null || true)"

log "stage $RELEASE_ID"
cp -a "$SRC_DIR/." "$new/"
[[ -f "$shared/.env" ]] && ln -sfn "$shared/.env" "$new/.env"   # secrets stay outside releases
(cd "$new" && $INSTALL_CMD)

log "switch current -> $RELEASE_ID"
switch_to "$new"
if pm2 describe "$APP_NAME" >/dev/null 2>&1; then
  pm2 reload "$APP_NAME" --update-env
else
  pm2 start "$current/ecosystem.config.js" --env production
fi

if healthy; then
  log "healthy: $RELEASE_ID"
  pm2 save >/dev/null
  # prune old releases (never the current or previous)
  ls -1dt "$releases"/*/ | tail -n +"$((KEEP_RELEASES + 1))" | while read -r old; do
    [[ "$(readlink -f "$old")" == "$(readlink -f "$current")" || "$(readlink -f "$old")" == "$previous" ]] || rm -rf "$old"
  done
  exit 0
fi

log "UNHEALTHY after $HEALTH_TRIES checks"
if [[ -n "$previous" && -d "$previous" ]]; then
  log "rollback -> $(basename "$previous")"
  switch_to "$previous"
  pm2 reload "$APP_NAME" --update-env
  healthy && log "rollback healthy" || log "rollback ALSO unhealthy - manual action required"
else
  log "no previous release to roll back to"
fi
exit 1
