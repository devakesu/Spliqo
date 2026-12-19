#!/usr/bin/env bash
set -euo pipefail

CMD="${1:-}"
SUBCMD="${2:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLIENT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# Switch to Flutter project root if invoked from workspace root
if [[ ! -f "pubspec.yaml" && -f "$CLIENT_DIR/pubspec.yaml" ]]; then
  cd "$CLIENT_DIR"
fi

# Only wrap run/test/build; pass daemon/devices/analyze/version straight through.
if [[ "$CMD" != "run" && "$CMD" != "test" && "$CMD" != "build" ]]; then
  exec flutter "$@"
fi

# Ensure ADB forward bridge is active when inside container using host ADB
if [[ ( "$CMD" == "run" || "$CMD" == "test" ) && -n "${ADB_SERVER_SOCKET:-}" ]] && ! pgrep -f "adb_forward_bridge.py" >/dev/null 2>&1; then
  nohup python3 "$WORKSPACE_ROOT/scripts/adb_forward_bridge.py" >/tmp/adb_forward_bridge.log 2>&1 &
fi

if ! command -v infisical >/dev/null 2>&1; then
  echo "ERROR: Infisical CLI is required for Flutter ${CMD}." >&2
  exit 1
fi

INFISICAL_ENV="${INFISICAL_ENVIRONMENT:-dev}"
PROJECT_ID="${INFISICAL_PROJECT_ID:-${INFISICAL_SECRETS_PROJECT_ID:-}}"

INFISICAL_COMMON_FLAGS=(--env="$INFISICAL_ENV")
if [[ -n "$PROJECT_ID" ]]; then
  INFISICAL_COMMON_FLAGS+=(--projectId="$PROJECT_ID")
fi
if [[ -n "${INFISICAL_SITE_URL:-}" ]]; then
  SITE_URL="${INFISICAL_SITE_URL%/}"
  [[ "$SITE_URL" != */api ]] && SITE_URL="${SITE_URL}/api"
  INFISICAL_COMMON_FLAGS+=(--domain="$SITE_URL")
fi

INFISICAL_PREFIX=()
if command -v direnv >/dev/null 2>&1 && [[ -f "$WORKSPACE_ROOT/.envrc" ]]; then
  INFISICAL_PREFIX=(direnv exec "$WORKSPACE_ROOT")
fi

# Export public build-time defines from Infisical /public
EXPORT_FLAGS=("${INFISICAL_COMMON_FLAGS[@]}" --path=/public --format=json)
DEFINES=()
while IFS= read -r line; do
  [[ -n "$line" ]] && DEFINES+=("$line")
done < <(
  "${INFISICAL_PREFIX[@]}" infisical export "${EXPORT_FLAGS[@]}" 2>/dev/null \
    | jq -r '.[] | "--dart-define=\(.key)=\(.value)"' 2>/dev/null \
    || true
)

# Determine whether this invocation needs the Android signing keystore from /ci
NEEDS_ANDROID_KEYSTORE=false
if [[ "$CMD" == "run" && "$(uname -s)" == "Linux" ]]; then
  NEEDS_ANDROID_KEYSTORE=true
elif [[ "$CMD" == "build" && ( "$SUBCMD" == "apk" || "$SUBCMD" == "appbundle" ) ]]; then
  NEEDS_ANDROID_KEYSTORE=true
fi

# Assemble Flutter arguments with subcommand preserved before --dart-define flags
if [[ "$CMD" == "build" && -n "$SUBCMD" ]]; then
  shift 2
  FLUTTER_ARGS=("$CMD" "$SUBCMD" "${DEFINES[@]}" "$@")
else
  shift
  FLUTTER_ARGS=("$CMD" "${DEFINES[@]}" "$@")
fi

if [[ "$NEEDS_ANDROID_KEYSTORE" != "true" ]]; then
  exec flutter "${FLUTTER_ARGS[@]}"
fi

# SECURITY: Require RAM-backed tmpfs (/dev/shm) and never fall back to disk.
if [[ ! -d /dev/shm || ! -w /dev/shm ]]; then
  echo "ERROR: /dev/shm is not available or writable; refusing to write Android keystore to disk." >&2
  exit 1
fi
if command -v stat >/dev/null 2>&1; then
  SHM_FSTYPE="$(stat -f -c %T /dev/shm 2>/dev/null || true)"
  if [[ "$SHM_FSTYPE" != "tmpfs" && "$SHM_FSTYPE" != "ramfs" ]]; then
    echo "ERROR: /dev/shm is not RAM-backed tmpfs/ramfs (got '${SHM_FSTYPE}'); refusing to write Android keystore to disk." >&2
    exit 1
  fi
fi

# Create the keystore file with 0600 permissions strictly in RAM and always wipe on exit/signal.
umask 077
TMP_JKS="$(mktemp -p /dev/shm --suffix=.jks)"
CHILD_PID=""

# shellcheck disable=SC2317 # Invoked indirectly via trap handlers
cleanup() {
  if [[ -n "${TMP_JKS}" && -e "${TMP_JKS}" ]]; then
    rm -f "${TMP_JKS}"
  fi
  TMP_JKS=""
}

# shellcheck disable=SC2317 # Invoked indirectly via trap handlers
forward_signal() {
  local sig="$1"
  if [[ -n "${CHILD_PID}" ]]; then
    kill -"${sig}" "${CHILD_PID}" 2>/dev/null || true
    for _ in $(seq 1 30); do
      if ! kill -0 "${CHILD_PID}" 2>/dev/null; then
        break
      fi
      sleep 0.1
    done
    if kill -0 "${CHILD_PID}" 2>/dev/null; then
      kill -KILL "${CHILD_PID}" 2>/dev/null || true
    fi
    wait "${CHILD_PID}" 2>/dev/null || true
  fi
  cleanup
  case "${sig}" in
    INT) exit 130 ;;
    TERM) exit 143 ;;
    HUP) exit 129 ;;
    *) exit 1 ;;
  esac
}

trap cleanup EXIT
trap 'forward_signal INT' INT
trap 'forward_signal TERM' TERM
trap 'forward_signal HUP' HUP

# SECURITY: Decode ANDROID_KEYSTORE_BASE64 strictly inside the RAM file and unset the
# base64 blob before invoking Flutter/Gradle. Pass all args positionally (no interpolation).
# shellcheck disable=SC2016 # Expanded inside inner bash -c, not in outer shell
INNER_SCRIPT='
  set -euo pipefail
  tmp_jks="$1"
  shift
  for var in ANDROID_KEYSTORE_BASE64 ANDROID_STORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
    if [[ -z "${!var:-}" ]]; then
      echo "ERROR: Missing required Infisical /ci secret: ${var}" >&2
      exit 1
    fi
  done
  printf "%s" "$ANDROID_KEYSTORE_BASE64" | base64 -d > "$tmp_jks"
  unset ANDROID_KEYSTORE_BASE64
  if [[ ! -s "$tmp_jks" ]]; then
    echo "ERROR: Decoded Android keystore is empty." >&2
    exit 1
  fi
  export ANDROID_KEYSTORE_PATH="$tmp_jks"
  exec flutter "$@"
'

RUN_FLAGS=("${INFISICAL_COMMON_FLAGS[@]}" --path=/ci --silent)

# Preserve stdin (fd 0) for interactive and `flutter run --machine` sessions while
# allowing this wrapper to intercept SIGINT/SIGTERM/SIGHUP and guarantee cleanup.
exec 3<&0
"${INFISICAL_PREFIX[@]}" infisical run "${RUN_FLAGS[@]}" -- \
  bash -c "$INNER_SCRIPT" _ "$TMP_JKS" "${FLUTTER_ARGS[@]}" <&3 &
CHILD_PID=$!
exec 3<&-

STATUS=0
wait "$CHILD_PID" || STATUS=$?
CHILD_PID=""
exit "$STATUS"
