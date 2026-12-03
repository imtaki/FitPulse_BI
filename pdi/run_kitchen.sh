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

exec "$KITCHEN_BIN" -file="$JOB_FILE" -level=Basic -logfile="$LOG_FILE" "$@"
