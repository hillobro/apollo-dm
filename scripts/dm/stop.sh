#!/usr/bin/env bash
set -euo pipefail

# Apollo 2.4.0 (Dameng DM8) Stop Script
#
# Usage:
#   Single-node (stop all 3 services):
#     ./scripts/stop.sh
#   Cluster (per-node role):
#     ./scripts/stop.sh adminservice configservice
#     ./scripts/stop.sh portal

VERSION="${APOLLO_VERSION:-2.4.0}"

if [[ $# -eq 0 ]]; then
  SERVICES=(portal adminservice configservice)
else
  SERVICES=("$@")
fi

stop_service() {
  local name="$1"
  local jar="apollo-${name}-${VERSION}.jar"
  local pids
  pids=$(ps -ef | awk -v pat="$jar" '$0 ~ /java/ && $0 ~ pat && $0 !~ /awk/ {print $2}')

  if [[ -z "$pids" ]]; then
    echo "[SKIP] ${name} is not running"
    return 0
  fi

  echo "[STOP] Stopping ${name} (PID: ${pids}) ..."
  kill $pids 2>/dev/null || true

  for i in $(seq 1 20); do
    local alive=0
    for p in $pids; do
      if kill -0 "$p" 2>/dev/null; then
        alive=1
      fi
    done
    if [[ "$alive" -eq 0 ]]; then
      echo "[OK] ${name} stopped (${i}s)"
      return 0
    fi
    sleep 1
  done

  echo "[WARN] ${name} did not exit within 20s, sending SIGKILL"
  kill -9 $pids 2>/dev/null || true
}

for svc in "${SERVICES[@]}"; do
  case "$svc" in
    configservice|adminservice|portal)
      stop_service "$svc"
      ;;
    *)
      echo "[ERROR] Unknown service: ${svc} (valid: configservice | adminservice | portal)"
      exit 1
      ;;
  esac
done
