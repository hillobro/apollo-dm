#!/usr/bin/env bash
set -euo pipefail

# Apollo 2.4.0 (Dameng DM8) Startup Script
#
# Usage:
#   Single-node (all 3 services):
#     ./scripts/start.sh
#   Cluster (per-node role):
#     ./scripts/start.sh configservice adminservice
#     ./scripts/start.sh portal
#
# Optional environment variables:
#   APOLLO_DM_HOME    Base directory containing configservice/, adminservice/, portal/
#   APOLLO_DM_LOG_DIR Log directory (default: <APOLLO_DM_HOME>/logs)
#   JVM_OPTS          JVM memory/GC options (default: -Xms512m -Xmx1024m)
#   META_URL          Meta server URL for adminservice registration check

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BASE_DIR="${APOLLO_DM_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
LOG_DIR="${APOLLO_DM_LOG_DIR:-${BASE_DIR}/logs}"
JVM_OPTS="${JVM_OPTS:--Xms512m -Xmx1024m}"
VERSION="${APOLLO_VERSION:-2.4.0}"

mkdir -p "$LOG_DIR"

# Prevent host HTTP proxy variables from interfering with local/internal health checks and Eureka
unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY no_proxy NO_PROXY

read_port() {
  local svc="$1"
  local fallback="$2"
  local cfg="${BASE_DIR}/${svc}/config/application.properties"
  if [[ -f "$cfg" ]]; then
    local p
    p=$(grep -E '^[[:space:]]*server\.port[[:space:]]*=' "$cfg" | tail -n 1 | cut -d= -f2 | tr -d '[:space:]' || true)
    if [[ -n "$p" ]]; then
      echo "$p"
      return
    fi
  fi
  echo "$fallback"
}

CONFIG_PORT="${CONFIG_PORT:-$(read_port configservice 8080)}"
ADMIN_PORT="${ADMIN_PORT:-$(read_port adminservice 8090)}"
PORTAL_PORT="${PORTAL_PORT:-$(read_port portal 8070)}"
META_URL="${META_URL:-http://127.0.0.1:${CONFIG_PORT}}"

if [[ $# -eq 0 ]]; then
  SERVICES=(configservice adminservice portal)
else
  SERVICES=("$@")
fi

start_service() {
  local name="$1"
  local jar="apollo-${name}-${VERSION}.jar"
  local dir="${BASE_DIR}/${name}"
  local log="${LOG_DIR}/apollo-dm-${name}.log"

  if [[ ! -f "${dir}/${jar}" ]]; then
    echo "[ERROR] Artifact not found: ${dir}/${jar}"
    return 1
  fi

  if ps -ef | awk -v pat="$jar" '$0 ~ /java/ && $0 ~ pat && $0 !~ /awk/ {found=1} END{exit !found}'; then
    echo "[SKIP] ${name} (${jar}) is already running"
    return 0
  fi

  echo "[START] Starting ${name} (log: ${log}) ..."
  (
    cd "$dir"
    nohup java ${JVM_OPTS} -jar "${jar}" </dev/null >> "${log}" 2>&1 &
  )
}

wait_url() {
  local desc="$1"
  local url="$2"
  local pattern="${3:-}"
  local timeout="${4:-75}"

  for i in $(seq 1 "$timeout"); do
    if out=$(curl -sf "$url" 2>/dev/null); then
      if [[ -z "$pattern" ]] || echo "$out" | grep -q "$pattern"; then
        echo "[OK] ${desc} is ready (${i}s)"
        return 0
      fi
    fi
    sleep 1
  done
  echo "[WARN] Timed out waiting for ${desc} (${timeout}s). Check logs in ${LOG_DIR}"
  return 1
}

for svc in "${SERVICES[@]}"; do
  case "$svc" in
    configservice)
      start_service configservice
      wait_url "configservice (${CONFIG_PORT})" "http://127.0.0.1:${CONFIG_PORT}/services/config" "${CONFIG_PORT}" 75
      ;;
    adminservice)
      start_service adminservice
      wait_url "adminservice (${ADMIN_PORT})" "${META_URL}/services/admin" "${ADMIN_PORT}" 75
      ;;
    portal)
      start_service portal
      wait_url "portal (${PORTAL_PORT})" "http://127.0.0.1:${PORTAL_PORT}/health" "UP" 75
      ;;
    *)
      echo "[ERROR] Unknown service: ${svc} (valid: configservice | adminservice | portal)"
      exit 1
      ;;
  esac
done

echo "=== Running Apollo DM processes ==="
ps -ef | awk -v ver="-${VERSION}.jar" '$0 ~ /java/ && $0 ~ /apollo-/ && $0 ~ ver && $0 !~ /awk/'
