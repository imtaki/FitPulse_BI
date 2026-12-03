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
  echo "Usage: $0 <path/to/transformation.ktr> [extra pan args...]" >&2
  exit 2
fi

TRANS_FILE="$1"
shift
[[ -f "$TRANS_FILE" ]] || { echo "ERROR: Transformation file not found: $TRANS_FILE" >&2; exit 1; }

PAN_BIN="${PDI_HOME:+${PDI_HOME}/pan.sh}"
if [[ -z "$PAN_BIN" || ! -x "$PAN_BIN" ]]; then
  PAN_BIN="$(command -v pan.sh || true)"
fi
[[ -n "$PAN_BIN" && -x "$PAN_BIN" ]] || {
  echo "ERROR: pan.sh not found. Set PDI_HOME or add pan.sh to PATH." >&2
  exit 127
}

LOG_DIR="$ROOT_DIR/logs/pdi"
mkdir -p "$LOG_DIR"
RUN_ID="${FITPULSE_RUN_ID:-$(date -u +%Y%m%dT%H%M%SZ)}"
LOG_FILE="$LOG_DIR/$(basename "$TRANS_FILE" .ktr)_${RUN_ID}.log"

exec "$PAN_BIN" -file="$TRANS_FILE" -level=Basic -logfile="$LOG_FILE" "$@"
