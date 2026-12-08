#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# != 1 || ! "$1" =~ ^[1-9][0-9]{0,17}$ ]]; then
  echo 'Usage: export_ml.sh <published-batch-id>' >&2
  exit 2
fi
exec "$root/pdi/psql.sh" -XAtq -v ON_ERROR_STOP=1 -v "batch=$1" < "$root/sql/etl/ML_export.sql"
