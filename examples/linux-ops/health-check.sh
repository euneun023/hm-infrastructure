#!/usr/bin/env bash
# Read-only Linux resource snapshot. No service, process, or configuration changes.
set -Eeuo pipefail
export LC_ALL=C

WARN_MEMORY_PCT="${WARN_MEMORY_PCT:-80}"
CRIT_MEMORY_PCT="${CRIT_MEMORY_PCT:-90}"
WARN_DISK_PCT="${WARN_DISK_PCT:-80}"
CRIT_DISK_PCT="${CRIT_DISK_PCT:-90}"
WARN_LOAD_PER_CORE="${WARN_LOAD_PER_CORE:-1.0}"
CRIT_LOAD_PER_CORE="${CRIT_LOAD_PER_CORE:-2.0}"
DISK_PATH="/"

usage() {
  cat <<'USAGE'
Usage: health-check.sh [--disk-path PATH] [--help]

Read-only checks:
  - CPU load average (1/5/15 minutes) normalized by online CPU count
  - Memory usage from /proc/meminfo (MemAvailable)
  - Disk usage for the selected path

Thresholds can be overridden with environment variables:
  WARN_MEMORY_PCT=80  CRIT_MEMORY_PCT=90
  WARN_DISK_PCT=80    CRIT_DISK_PCT=90
  WARN_LOAD_PER_CORE=1.0  CRIT_LOAD_PER_CORE=2.0
USAGE
}

while (($#)); do
  case "$1" in
    --disk-path)
      [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --disk-path requires a path" >&2; exit 2; }
      DISK_PATH="$2"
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

is_percent() {
  awk -v n="$1" 'BEGIN { exit !(n ~ /^[0-9]+([.][0-9]+)?$/ && n >= 0 && n <= 100) }'
}

is_positive_number() {
  awk -v n="$1" 'BEGIN { exit !(n ~ /^[0-9]+([.][0-9]+)?$/ && n > 0) }'
}

for threshold in "$WARN_MEMORY_PCT" "$CRIT_MEMORY_PCT" "$WARN_DISK_PCT" "$CRIT_DISK_PCT"; do
  is_percent "$threshold" || { echo "ERROR: percentage thresholds must be between 0 and 100" >&2; exit 2; }
done
for threshold in "$WARN_LOAD_PER_CORE" "$CRIT_LOAD_PER_CORE"; do
  is_positive_number "$threshold" || { echo "ERROR: load thresholds must be positive numbers" >&2; exit 2; }
done

if awk -v w="$WARN_MEMORY_PCT" -v c="$CRIT_MEMORY_PCT" 'BEGIN { exit !(w <= c) }' &&
   awk -v w="$WARN_DISK_PCT" -v c="$CRIT_DISK_PCT" 'BEGIN { exit !(w <= c) }' &&
   awk -v w="$WARN_LOAD_PER_CORE" -v c="$CRIT_LOAD_PER_CORE" 'BEGIN { exit !(w <= c) }'; then
  :
else
  echo "ERROR: warning thresholds must not exceed critical thresholds" >&2
  exit 2
fi

warnings=0
criticals=0
errors=0

report_value() {
  local label="$1" state="$2" detail="$3"
  printf '[%-5s] %-24s %s\n' "$state" "$label" "$detail"
  case "$state" in
    WARN) warnings=$((warnings + 1)) ;;
    CRIT) criticals=$((criticals + 1)) ;;
    ERROR) errors=$((errors + 1)) ;;
  esac
}

printf '%s\n' '======================================================='
printf '%s\n' 'HM LINUX RESOURCE HEALTH CHECK (READ-ONLY)'
printf '%s\n' '======================================================='
printf 'Generated: %s\n' "$(date --iso-8601=seconds 2>/dev/null || date)"
printf 'Host:      %s\n' "$(hostname 2>/dev/null || printf 'unknown')"
printf 'Disk path: %s\n\n' "$DISK_PATH"

# CPU load is not instantaneous CPU utilization; it is the scheduler load average.
if [[ -r /proc/loadavg ]]; then
  read -r load1 load5 load15 _ < /proc/loadavg
  cpu_count="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || printf '1')"
  [[ "$cpu_count" =~ ^[1-9][0-9]*$ ]] || cpu_count=1
  load_per_core="$(awk -v avg="$load1" -v cpus="$cpu_count" 'BEGIN { printf "%.2f", avg / cpus }')"
  if awk -v n="$load_per_core" -v c="$CRIT_LOAD_PER_CORE" 'BEGIN { exit !(n >= c) }'; then
    state=CRIT
  elif awk -v n="$load_per_core" -v w="$WARN_LOAD_PER_CORE" 'BEGIN { exit !(n >= w) }'; then
    state=WARN
  else
    state=PASS
  fi
  report_value "CPU load / core" "$state" "1m=${load1}, 5m=${load5}, 15m=${load15}; cores=${cpu_count}; 1m/core=${load_per_core}"
else
  report_value "CPU load / core" ERROR "/proc/loadavg is unavailable"
fi

if [[ -r /proc/meminfo ]]; then
  memory_values="$(awk '
    /^MemTotal:/ { total=$2 }
    /^MemAvailable:/ { available=$2 }
    END {
      if (total > 0 && available >= 0) {
        used=total-available
        printf "%.1f %.1f %.1f", total/1024, used/1024, used*100/total
      } else {
        exit 1
      }
    }
  ' /proc/meminfo)" || memory_values=""
  if [[ -n "$memory_values" ]]; then
    read -r mem_total_mb mem_used_mb mem_used_pct <<< "$memory_values"
    if awk -v n="$mem_used_pct" -v c="$CRIT_MEMORY_PCT" 'BEGIN { exit !(n >= c) }'; then
      state=CRIT
    elif awk -v n="$mem_used_pct" -v w="$WARN_MEMORY_PCT" 'BEGIN { exit !(n >= w) }'; then
      state=WARN
    else
      state=PASS
    fi
    report_value "Memory usage" "$state" "${mem_used_mb}MiB / ${mem_total_mb}MiB (${mem_used_pct}%)"
  else
    report_value "Memory usage" ERROR "could not parse MemTotal/MemAvailable from /proc/meminfo"
  fi
else
  report_value "Memory usage" ERROR "/proc/meminfo is unavailable"
fi

if command -v df >/dev/null 2>&1; then
  disk_used_pct="$(df -P "$DISK_PATH" 2>/dev/null | awk 'NR==2 { gsub(/%/, "", $5); print $5; exit }')"
  if [[ "$disk_used_pct" =~ ^[0-9]+$ ]]; then
    if awk -v n="$disk_used_pct" -v c="$CRIT_DISK_PCT" 'BEGIN { exit !(n >= c) }'; then
      state=CRIT
    elif awk -v n="$disk_used_pct" -v w="$WARN_DISK_PCT" 'BEGIN { exit !(n >= w) }'; then
      state=WARN
    else
      state=PASS
    fi
    disk_line="$(df -P -h "$DISK_PATH" 2>/dev/null | awk 'NR==2 { print $3 " used / " $2 " total; available " $4; exit }')"
    report_value "Disk usage" "$state" "${disk_used_pct}% (${disk_line:-details unavailable})"
  else
    report_value "Disk usage" ERROR "df could not inspect path: $DISK_PATH"
  fi
else
  report_value "Disk usage" ERROR "df command is unavailable"
fi

printf '\nWarnings: %d | Critical: %d | Collection errors: %d\n' "$warnings" "$criticals" "$errors"
if (( errors > 0 )); then
  exit 2
elif (( warnings > 0 || criticals > 0 )); then
  exit 1
fi
exit 0
