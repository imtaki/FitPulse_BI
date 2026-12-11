#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -f "$ROOT_DIR/.env" ]]; then
  # Match Compose precedence when the caller selects another stack or port.
  overrides=()
  for key in POSTGRES_HOST POSTGRES_PORT POSTGRES_DB POSTGRES_USER POSTGRES_PASSWORD MONGO_HOST MONGO_PORT MONGO_DB MONGO_INITDB_ROOT_USERNAME MONGO_INITDB_ROOT_PASSWORD USDA_API_KEY; do
    [[ -z "${!key+x}" ]] || overrides+=("$key=${!key}")
  done
  set -a
  # shellcheck disable=SC1091
  source "$ROOT_DIR/.env"
  set +a
  if (( ${#overrides[@]} )); then export "${overrides[@]}"; fi
fi

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <path/to/job.kjb> [extra kitchen args...]" >&2
  exit 2
fi

JOB_FILE="$1"
shift
[[ -f "$JOB_FILE" ]] || { echo "ERROR: Job file not found: $JOB_FILE" >&2; exit 1; }

export POSTGRES_HOST="${POSTGRES_HOST:-localhost}" POSTGRES_PORT="${POSTGRES_PORT:-5432}"

case "$(basename "$JOB_FILE")" in
  J11_ml.kjb)
    if [[ $# != 1 || "$1" != -param:ML_OUTPUT_DIR=* ]]; then
      echo 'Provide exactly one -param:ML_OUTPUT_DIR=<Weka output directory>' >&2
      exit 2
    fi
    export FITPULSE_DB_BACKEND="${FITPULSE_DB_BACKEND:-compose}"
    exec "$ROOT_DIR/pdi/run_ml_load.sh" "${1#*=}"
    ;;
esac

PDI_HOME="${PDI_HOME:-$ROOT_DIR/pdi/runtime/data-integration}"
KITCHEN_BIN="${PDI_HOME:+${PDI_HOME}/kitchen.sh}"
if [[ -z "$KITCHEN_BIN" || ! -x "$KITCHEN_BIN" ]]; then
  KITCHEN_BIN="$(command -v kitchen.sh || true)"
fi
[[ -n "$KITCHEN_BIN" && -x "$KITCHEN_BIN" ]] || {
  echo "ERROR: kitchen.sh not found. Set PDI_HOME or add kitchen.sh to PATH." >&2
  exit 127
}

LOG_DIR="$ROOT_DIR/logs/pdi"
mkdir -p "$LOG_DIR"
RUN_ID="${FITPULSE_RUN_ID:-$(date -u +%Y%m%dT%H%M%SZ)}"
LOG_FILE="$LOG_DIR/$(basename "$JOB_FILE" .kjb)_${RUN_ID}.log"
export POSTGRES_DB="${POSTGRES_DB:-fitpulse}" POSTGRES_USER="${POSTGRES_USER:-fitpulse}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-change-me-for-local-use}"
export MONGO_HOST="${MONGO_HOST:-localhost}" MONGO_PORT="${MONGO_PORT:-27017}" MONGO_DB="${MONGO_DB:-fitpulse}"
export MONGO_INITDB_ROOT_USERNAME="${MONGO_INITDB_ROOT_USERNAME:-fitpulse}"
export MONGO_INITDB_ROOT_PASSWORD="${MONGO_INITDB_ROOT_PASSWORD:-change-me-for-local-use}"
export FOOD_FIXTURE_DIR="${FOOD_FIXTURE_DIR:-$ROOT_DIR/data/samples}" USDA_API_KEY="${USDA_API_KEY:-}"
if [[ "$FOOD_FIXTURE_DIR" != /* ]]; then FOOD_FIXTURE_DIR="$PWD/$FOOD_FIXTURE_DIR"; fi
state="$(mktemp -d)"
trap 'rm -rf "$state"' EXIT
mkdir -p "$state/.kettle"
export KETTLE_HOME="$state"
for key in $(compgen -e); do
  case "$key" in
    POSTGRES_*|MONGO_*|USDA_API_KEY|FOOD_FIXTURE_DIR|FITPULSE_RUN_ID|J90_*)
      value="${!key}"
      value="${value//\\/\\\\}"
      value="${value//$'\n'/\\n}"
      value="${value//$'\r'/\\r}"
      printf '%s=%s\n' "$key" "$value"
      ;;
  esac
done > "$state/.kettle/kettle.properties"
kitchen=("$KITCHEN_BIN")
if [[ "$(uname -s)-$(uname -m)" == Darwin-arm64 ]]; then
  # The upstream launcher rejects ARM because its SWT GUI has no native library.
  # Kitchen is headless and can start directly with the bundled Java launcher.
  java="${PENTAHO_JAVA_HOME:-${JAVA_HOME:-$(/usr/libexec/java_home -v '11+' 2>/dev/null)}}/bin/java"
  kitchen=("$java" -Xmx1g
    --add-opens=java.base/java.net=ALL-UNNAMED
    --add-opens=java.base/java.lang=ALL-UNNAMED
    --add-opens=java.base/sun.net.www.protocol.jar=ALL-UNNAMED
    "-Duser.home=$state" "-DKETTLE_HOME=$state" -jar "$PDI_HOME/launcher/launcher.jar"
    -lib ../libswt/osx64 -main org.pentaho.di.kitchen.Kitchen)
  JOB_FILE="$(cd "$(dirname "$JOB_FILE")" && pwd)/$(basename "$JOB_FILE")"
  cd "$PDI_HOME"
fi

case "$(basename "$JOB_FILE")" in
  J01_*|J02_*|J03_*)
    source "$ROOT_DIR/pdi/stage_parameters.sh" "$JOB_FILE" "$@"
    status=0
    "${kitchen[@]}" -file="$JOB_FILE" -level=Basic -logfile="$LOG_FILE" "${stage_args[@]}" || status=$?
    record_stage "$status"
    exit "$status"
    ;;
  J06_*|J07_*|J08_*|J09_*|J10_*)
    batch=
    for argument in "$@"; do
      [[ "$argument" == -param:BATCH_ID=* ]] || continue
      if [[ -n "$batch" || ! "${argument#*=}" =~ ^[1-9][0-9]{0,17}$ ]]; then
        echo "Provide exactly one positive -param:BATCH_ID" >&2
        exit 2
      fi
      batch="${argument#*=}"
    done
    [[ -n "$batch" ]] || { echo "A positive -param:BATCH_ID is required" >&2; exit 2; }
    ;;
esac

"${kitchen[@]}" -file="$JOB_FILE" -level=Basic -logfile="$LOG_FILE" "$@"
