#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -f "$ROOT_DIR/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$ROOT_DIR/.env"
  set +a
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
  J04_*|J05_*)
    batch= fixtures=true category=Fruits max_pages=2
    for argument in "$@"; do
      case "$argument" in
        -param:BATCH_ID=*) batch="${argument#*=}" ;;
        -param:USE_FIXTURES=*) fixtures="${argument#*=}" ;;
        -param:FOOD_CATEGORY=*) category="${argument#*=}" ;;
        -param:API_MAX_PAGES=*) max_pages="${argument#*=}" ;;
      esac
    done
    job="$(basename "$JOB_FILE")"
    exec "$ROOT_DIR/pdi/run_food.sh" "${job:0:3}" "$batch" "$fixtures" "$category" "$max_pages"
    ;;
esac

# J90 streams validated CSVs into the same landing tables without a desktop PDI installation.
case "$(basename "$JOB_FILE")" in
  J01_*|J02_*|J03_*)
    if [[ "${FITPULSE_MANAGED:-}" == 1 ]]; then
      source "$ROOT_DIR/pdi/stage_parameters.sh" "$JOB_FILE" "$@"
      source "$ROOT_DIR/pdi/copy_stage.sh"
      exit
    fi
    ;;
esac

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

case "$(basename "$JOB_FILE")" in
  J01_*|J02_*|J03_*)
    source "$ROOT_DIR/pdi/stage_parameters.sh" "$JOB_FILE" "$@"
    status=0
    "$KITCHEN_BIN" -file="$JOB_FILE" -level=Basic -logfile="$LOG_FILE" "${stage_args[@]}" || status=$?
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

exec "$KITCHEN_BIN" -file="$JOB_FILE" -level=Basic -logfile="$LOG_FILE" "$@"
