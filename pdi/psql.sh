#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${FITPULSE_DB_BACKEND:-native}" == compose ]]; then
  exec docker compose -f "$root/compose.yaml" exec -T postgres sh -c '
    export PGPASSWORD="$POSTGRES_PASSWORD"
    exec psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" "$@"
  ' psql "$@"
fi
exec psql "$@"
