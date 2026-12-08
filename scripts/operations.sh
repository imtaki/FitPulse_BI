#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
command="$1"
shift
compose=(docker compose -f "$root/compose.yaml")

if [[ "$command" == cron ]]; then
  if [[ "${1:-}" == --dry-run && $# == 1 ]]; then
    # Cron treats percent signs specially even inside quoted shell arguments.
    printf '0 3 * * * "%s/fitpulse" cron >> "%s/logs/cron.log" 2>&1\n' "${root//%/\\%}" "${root//%/\\%}"
    exit
  fi
  if [[ $# != 0 ]]; then echo "Usage: ./fitpulse cron [--dry-run]" >&2; exit 2; fi
  printf 'Scheduled J90 started at %s\n' "$(date -u +%FT%TZ)"
  "${compose[@]}" up -d --wait postgres mongodb
  exec "$root/fitpulse" etl --mode incremental --fixtures --trigger cron
fi

mode="${1:---fixture}"
case "$mode" in
  --fixture) mode=fixture ;;
  --full) mode=full ;;
  *) echo "Usage: ./fitpulse demo [--fixture|--full]" >&2; exit 2 ;;
esac
if [[ $# -gt 1 ]]; then echo "Usage: ./fitpulse demo [--fixture|--full]" >&2; exit 2; fi

started=$SECONDS
"$root/fitpulse" up
printf 'Services healthy in %ss\n' "$((SECONDS - started))"
export FITPULSE_DB_BACKEND=compose
for migration in "$root"/sql/migrations/*.sql; do
  printf 'Applying %s\n' "${migration##*/}"
  "$root/pdi/psql.sh" -Xq -v ON_ERROR_STOP=1 < "$migration"
done
"${compose[@]}" exec -T postgres sh -c '
  export PGPASSWORD="$POSTGRES_PASSWORD"
  exec psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"
' <<'SQL'
\getenv grafana_password FITPULSE_GRAFANA_DB_PASSWORD
SELECT 'CREATE ROLE fitpulse_grafana LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname='fitpulse_grafana') \gexec
ALTER ROLE fitpulse_grafana PASSWORD :'grafana_password';
GRANT fitpulse_reporting TO fitpulse_grafana;
SQL
etl_started=$SECONDS
"$root/fitpulse" etl --mode "$mode" --trigger demo
printf 'J90 %s completed in %ss\n' "$mode" "$((SECONDS - etl_started))"
"$root/pdi/psql.sh" -X -v ON_ERROR_STOP=1 <<'SQL'
SET ROLE fitpulse_grafana;
SELECT * FROM reporting.kpi;
SELECT 1 / count(*) FROM reporting.published_batch;
SQL
"${compose[@]}" exec -T grafana sh -c '
  authorization="$(printf "%s:%s" "$GF_SECURITY_ADMIN_USER" "$GF_SECURITY_ADMIN_PASSWORD" | base64 | tr -d "\n")"
  wget -q -O /dev/null --header="Authorization: Basic $authorization" \
    http://localhost:3000/api/dashboards/uid/fitpulse-overview &&
  wget -q -O /dev/null --header="Authorization: Basic $authorization" \
    http://localhost:3000/api/dashboards/uid/fitpulse-operations &&
  wget -q -O /dev/null --header="Authorization: Basic $authorization" \
    http://localhost:3000/api/datasources/uid/fitpulse-postgres/health
'
grafana_address="$("${compose[@]}" port grafana 3000)"
printf 'Demo ready in %ss. Open http://%s/d/fitpulse-overview\n' "$((SECONDS - started))" "$grafana_address"
