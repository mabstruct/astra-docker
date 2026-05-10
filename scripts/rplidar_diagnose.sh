#!/usr/bin/env bash
# RPLIDAR Remote Diagnostic Script
# Purpose: Run lidar diagnostics ON THE ROBOT from the development machine.
# Supports two invocation modes:
#   1) Using helper function `rosbot_exec` if already sourced in shell.
#   2) Using SSH variables: export ROSBOT_HOST=ip ROSBOT_USER=rosbot (or other user).
# Output: JSON summary + optional markdown report in ./reports
#
# Usage examples:
#   ./scripts/rplidar_diagnose.sh                # auto-detect mode
#   FORCE_SSH=1 ./scripts/rplidar_diagnose.sh    # force SSH mode even if rosbot_exec exists
#   OUTPUT_MARKDOWN=1 ./scripts/rplidar_diagnose.sh
#
# Environment variables:
#   ROSBOT_HOST      Robot hostname / IP (required for SSH mode)
#   ROSBOT_USER      SSH user (default: rosbot)
#   LIDAR_CONTAINER  Container name (default: rplidar)
#   LIDAR_PORT_ENV   Host env var defining lidar serial (default: LIDAR_SERIAL)
#   OUTPUT_JSON      Path to write JSON (default: reports/rplidar-diagnostic-latest.json)
#   OUTPUT_MARKDOWN  If set (non-empty), also write a Markdown report
#
set -euo pipefail

LIDAR_CONTAINER=${LIDAR_CONTAINER:-rplidar}
LIDAR_PORT_ENV=${LIDAR_PORT_ENV:-LIDAR_SERIAL}
ROSBOT_USER=${ROSBOT_USER:-rosbot}
OUTPUT_JSON=${OUTPUT_JSON:-reports/rplidar-diagnostic-latest.json}
TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
WORKDIR_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
REPORTS_DIR="${WORKDIR_ROOT}/reports"
mkdir -p "${REPORTS_DIR}"

_have_rosbot_exec() { 
  # Test if rosbot_exec is actually callable (not just declared but unusable)
  if command -v rosbot_exec >/dev/null 2>&1; then
    # Try a test call to see if it works
    if rosbot_exec "printf TEST" >/dev/null 2>&1; then
      return 0
    fi
  fi
  return 1
}

# Determine SSH target resolution. Precedence:
# 1) ROSBOT_TARGET (full spec: alias OR user@host)
# 2) ROSBOT_HOST (if looks like IP/hostname + optional user via ROSBOT_USER)
#    - If ROSBOT_HOST contains non-numeric / non-dot chars AND no '@', we treat it as alias
# 3) Otherwise blank (caller handles error)
_resolve_ssh_target() {
  if [[ -n "${ROSBOT_TARGET:-}" ]]; then
    echo "${ROSBOT_TARGET}"
    return 0
  fi
  if [[ -n "${ROSBOT_HOST:-}" ]]; then
    if [[ "${ROSBOT_HOST}" == *"@"* ]]; then
      # User embedded already (e.g. rosbot@192.168.0.10)
      echo "${ROSBOT_HOST}"
      return 0
    fi
    # If host part contains only digits and dots treat as IP -> prepend user
    if [[ "${ROSBOT_HOST}" =~ ^[0-9.]+$ ]]; then
      echo "${ROSBOT_USER}@${ROSBOT_HOST}"
    else
      # Likely an alias defined in ~/.ssh/config -> use as-is (identity, user from config)
      echo "${ROSBOT_HOST}"
    fi
    return 0
  fi
  return 1
}

SSH_TARGET=$(_resolve_ssh_target || true)

_run_remote() {
  local cmd="$1"
  # If ROSBOT_TARGET is explicitly set, prefer SSH even if rosbot_exec exists
  if [[ -z "${FORCE_SSH:-}" && -z "${ROSBOT_TARGET:-}" && _have_rosbot_exec ]]; then
    # shellcheck disable=SC2086
    rosbot_exec "$cmd" 2>&1 || true
  else
    if [[ -z "${SSH_TARGET:-}" ]]; then
      echo "REMOTE_MODE_UNAVAILABLE"
      return 12
    fi
    ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 "${SSH_TARGET}" "$cmd" 2>&1 || true
  fi
}

json_escape() { python3 -c 'import json,sys; print(json.dumps(sys.stdin.read().rstrip()))'; }

section() { echo "--- $1 ---"; }

echo "[INFO] Starting remote RPLIDAR diagnostic at ${TS}" >&2

# 0. Remote capability check (before doing heavy work)
remote_capability=true
if ! _have_rosbot_exec && [[ -z "${SSH_TARGET:-}" ]]; then
  remote_capability=false
fi

if ! $remote_capability; then
  error_json=$(cat <<EOF
{
  "timestamp": "${TS}",
  "error": "No rosbot_exec function and ROSBOT_HOST unset. Cannot reach robot.",
  "action_required": "Source ai-agent-quickstart or export ROSBOT_HOST and optionally ROSBOT_USER."
}
EOF
)
  printf '%s\n' "$error_json" > "${OUTPUT_JSON}"
  echo "[ERROR] Remote access not configured. Wrote ${OUTPUT_JSON}" >&2
  exit 3
fi

# Determine remote mode and announce
if [[ -z "${FORCE_SSH:-}" && -z "${ROSBOT_TARGET:-}" && _have_rosbot_exec ]]; then
  echo "[INFO] Remote mode: rosbot_exec function (shell helper)" >&2
else
  echo "[INFO] Remote mode: direct SSH target='${SSH_TARGET}'" >&2
fi

if [[ -n "${ROSBOT_HOST:-}" && "${ROSBOT_HOST}" =~ ^[0-9.]+$ && -n "${ROSBOT_TARGET:-}" ]]; then
  echo "[DEBUG] Both ROSBOT_HOST and ROSBOT_TARGET set; preferring explicit ROSBOT_TARGET (${ROSBOT_TARGET})" >&2
fi

if [[ -n "${DEBUG:-}" ]]; then
  echo "[DEBUG] FORCE_SSH='${FORCE_SSH:-}' ROSBOT_HOST='${ROSBOT_HOST:-}' ROSBOT_TARGET='${ROSBOT_TARGET:-}' SSH_TARGET='${SSH_TARGET:-}'" >&2
fi

# Simple connectivity / login test
echo "[INFO] Verifying remote login..." >&2
login_test=$(_run_remote "printf RPLIDAR_LOGIN_OK")
if echo "$login_test" | tr -d '\r' | grep -q "RPLIDAR_LOGIN_OK"; then
  echo "[INFO] Remote login success" >&2
else
  echo "[WARN] Primary remote login test failed (no marker). Raw output: '${login_test}'" >&2
  # If permission denied and we used an IP form with user@host, try alias fallback 'rosbot-ai' automatically once
  attempted_alias_fallback=false
  if echo "$login_test" | grep -qi 'Permission denied' && [[ -z "${ROSBOT_TARGET:-}" ]]; then
    if [[ -z "${FORCE_SSH:-}" && _have_rosbot_exec ]]; then
      echo "[INFO] Switching to direct SSH alias fallback (rosbot-ai)" >&2
      FORCE_SSH=1
    fi
    if [[ "${SSH_TARGET}" == *"@"* ]]; then
      : # likely embedded user; proceed
    fi
    SSH_TARGET="rosbot-ai"
    attempted_alias_fallback=true
    login_test=$(_run_remote "printf RPLIDAR_ALIAS_OK")
    if echo "$login_test" | tr -d '\r' | grep -q "RPLIDAR_ALIAS_OK"; then
      echo "[INFO] Alias fallback login success (rosbot-ai)" >&2
    fi
  fi
  if ! echo "$login_test" | tr -d '\r' | grep -q 'RPLIDAR_.*_OK'; then
    # Attempt alt fallback if rosbot_exec exists and we weren't using it
    if [[ -n "${FORCE_SSH:-}" && _have_rosbot_exec ]]; then
      echo "[INFO] Trying rosbot_exec fallback" >&2
      unset FORCE_SSH
      login_test=$(_run_remote "printf RPLIDAR_EXEC_OK")
    fi
  fi
  if ! echo "$login_test" | tr -d '\r' | grep -q 'RPLIDAR_.*_OK'; then
    echo "[ERROR] Remote login failed after all fallbacks. Aborting." >&2
    fail_json=$(cat <<EOF
{
  "timestamp": "${TS}",
  "error": "Remote login test failed",
  "raw_output": $(printf '%s' "${login_test}" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read().strip()))'),
  "attempted_alias_fallback": ${attempted_alias_fallback}
}
EOF
)
    printf '%s\n' "$fail_json" > "${OUTPUT_JSON}"
    exit 4
  else
    echo "[INFO] Remote login success via fallback" >&2
  fi
fi

if [[ -n "${DEBUG:-}" ]]; then
  echo "[DEBUG] Using device env var: ${LIDAR_PORT_ENV}" >&2
fi

# 1. Container presence
raw_ps=$(_run_remote "docker ps --format '{{.Names}} {{.Status}}'")
container_running=false
container_status="missing"
if echo "$raw_ps" | grep -q "^${LIDAR_CONTAINER} "; then
  container_running=true
  container_status=$(echo "$raw_ps" | awk -v c="$LIDAR_CONTAINER" '$1==c{ $1=""; sub(/^ /,""); print }')
fi

# 2. Device variable + existence
lidar_dev_host=$(_run_remote "echo \$${LIDAR_PORT_ENV}")
if [[ -z "${lidar_dev_host}" || "${lidar_dev_host}" == *"${LIDAR_PORT_ENV}"* ]]; then
  lidar_dev_host="(unset)"
fi
echo "[INFO] Device env var ${LIDAR_PORT_ENV} value: ${lidar_dev_host}" >&2

lidar_dev_exists=false
if [[ "$lidar_dev_host" != "(unset)" ]]; then
  dev_ls=$(_run_remote "ls -l ${lidar_dev_host}")
  if ! echo "$dev_ls" | grep -qi 'No such'; then
    lidar_dev_exists=true
  fi
fi

# 3. Device inside container
container_dev_exists=false
if $container_running; then
  dev_in_container=$(_run_remote "docker exec ${LIDAR_CONTAINER} ls -l /dev/ttyUSB0")
  if ! echo "$dev_in_container" | grep -qi 'No such'; then
    container_dev_exists=true
  fi
fi
echo "[INFO] Container running: ${container_running} | Device on host: ${lidar_dev_exists} | In container: ${container_dev_exists}" >&2

# 4. Topics (only attempt if running)
scan_topic_present=false
scan_info=""
scan_rate_hz=""
if $container_running; then
  topics=$(_run_remote "docker exec ${LIDAR_CONTAINER} bash -lc 'source /opt/ros/humble/setup.bash && ros2 topic list' | tr -d '\r'")
  if echo "$topics" | grep -q '^/scan$'; then
    scan_topic_present=true
    scan_info=$(_run_remote "docker exec ${LIDAR_CONTAINER} bash -lc 'source /opt/ros/humble/setup.bash && ros2 topic info /scan' | tr -d '\r'")
    # short sample for rate (timeout pattern to avoid blocking forever)
    scan_rate_hz=$(_run_remote "docker exec ${LIDAR_CONTAINER} bash -lc 'source /opt/ros/humble/setup.bash && timeout 5 ros2 topic hz /scan 2>/dev/null | tail -1' | tr -d '\r'") || true
  fi
fi

# 5. Log error extraction
log_errors=""
if $container_running; then
  log_errors=$(_run_remote "docker logs ${LIDAR_CONTAINER} 2>&1 | egrep -i 'error|fail|timeout|baud|crc' | tail -20 | sed 's/"/\\"/g' || true")
fi

# 6. Baud rate heuristic
# Parse command used to launch container from inspect if needed (fallback to compose default 256000)
current_baud="unknown"
if $container_running; then
  inspect_cmd=$(_run_remote "docker inspect --format='{{join .Config.Cmd \" \"}}' ${LIDAR_CONTAINER}")
  if echo "$inspect_cmd" | grep -q 'serial_baudrate:='; then
    current_baud=$(echo "$inspect_cmd" | sed -n 's/.*serial_baudrate:=\([0-9]*\).*/\1/p')
  else
    current_baud="(implicit default likely 256000)"
  fi
fi

# 7. Classification
issue_class="undetermined"
recommendation="Collect more data"
if ! $container_running; then
  issue_class="container_missing"
  recommendation="Start compose service: docker compose up -d rplidar"
elif $container_running && ! $scan_topic_present && ! $lidar_dev_exists; then
  issue_class="host_device_missing"
  recommendation="Identify correct device: dmesg | grep -i lidar ; export ${LIDAR_PORT_ENV}=/dev/ttyUSBX and re-up compose"
elif $container_running && ! $scan_topic_present && $lidar_dev_exists && ! $container_dev_exists; then
  issue_class="device_not_mapped"
  recommendation="Ensure compose devices mapping uses ${LIDAR_PORT_ENV} and value is exported before docker compose up"
elif $container_running && ! $scan_topic_present && $container_dev_exists; then
  issue_class="no_scan_output"
  recommendation="Try lower baud: change serial_baudrate:=115200; check logs for timeouts"
elif $container_running && $scan_topic_present && [[ -z "$scan_rate_hz" ]]; then
  issue_class="zero_rate"
  recommendation="Check for timeouts in logs; lower baud or replace USB cable"
elif $container_running && $scan_topic_present && [[ "$scan_rate_hz" =~ [0-9] ]]; then
  issue_class="operational"
  recommendation="No action; integrate downstream"
fi

# 8. JSON assembly
json_output=$(cat <<EOF
{
  "timestamp": "${TS}",
  "container_running": ${container_running},
  "container_status": $(printf '%s' "$container_status" | json_escape),
  "device_env_var": "${LIDAR_PORT_ENV}",
  "device_path": $(printf '%s' "$lidar_dev_host" | json_escape),
  "host_device_exists": ${lidar_dev_exists},
  "container_device_exists": ${container_dev_exists},
  "scan_topic_present": ${scan_topic_present},
  "scan_rate_line": $(printf '%s' "$scan_rate_hz" | json_escape),
  "baud_rate": $(printf '%s' "$current_baud" | json_escape),
  "issue_classification": $(printf '%s' "$issue_class" | json_escape),
  "recommendation": $(printf '%s' "$recommendation" | json_escape),
  "log_errors_tail": $(printf '%s' "$log_errors" | json_escape)
}
EOF
)

printf '%s
' "$json_output" > "${OUTPUT_JSON}"
echo "[INFO] JSON written to ${OUTPUT_JSON}" >&2

if [[ -n "${OUTPUT_MARKDOWN:-}" ]]; then
  md_file="${REPORTS_DIR}/rplidar-diagnostic-$(date +%Y%m%d-%H%M%S).md"
  {
    echo "# RPLIDAR Diagnostic Snapshot (${TS})"
    echo
    echo '```json'
    printf '%s
' "$json_output"
    echo '```'
    echo "## Summary"
    echo "- Issue Class: ${issue_class}"
    echo "- Recommendation: ${recommendation}"
    echo "- Baud: ${current_baud}"
    echo "- Scan Topic Present: ${scan_topic_present}" 
  } > "$md_file"
  echo "[INFO] Markdown report: $md_file" >&2
fi

echo "[INFO] Classification: ${issue_class}" >&2
echo "[INFO] Recommendation: ${recommendation}" >&2

# Exit code heuristic: non-zero if not operational
if [[ "$issue_class" != "operational" ]]; then
  exit 2
fi
exit 0
