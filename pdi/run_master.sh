#!/usr/bin/env bash
# Translate the operator interface to Kitchen parameters and hold the session lock.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
mode=fixture fixtures=false publish=true category=Fruits pages=2 trigger=manual resume=
while (( $# )); do
  case "$1" in
    --mode) mode="${2:?Missing ETL mode}"; shift ;;
    --fixtures) fixtures=true ;;
    --no-publish) publish=false ;;
    --food-category) category="${2:?Missing food category}"; shift ;;
    --api-max-pages) pages="${2:?Missing page limit}"; shift ;;
    --trigger) trigger="${2:?Missing trigger}"; shift ;;
    --resume) resume="${2:?Missing run ID}"; shift ;;
    -h|--help)
      echo 'Usage: ./fitpulse etl [--mode fixture|full|incremental] [--fixtures] [--no-publish] [--food-category NAME] [--api-max-pages 1..99] [--resume RUN_ID]'
      exit ;;
    *) echo "Unknown ETL option: $1" >&2; exit 2 ;;
  esac
  shift
done
[[ "$mode" == fixture || "$mode" == full || "$mode" == incremental ]] || { echo 'Invalid ETL mode.' >&2; exit 2; }
[[ "$fixtures" == false || "$mode" == incremental ]] || { echo '--fixtures requires incremental mode.' >&2; exit 2; }
[[ "$mode" != fixture ]] || fixtures=true
[[ "$category" =~ ^[[:alnum:]_\ -]{1,80}$ ]] || { echo 'Invalid food category.' >&2; exit 2; }
[[ "$pages" =~ ^[1-9][0-9]?$ ]] || { echo 'API page limit must be 1–99.' >&2; exit 2; }
[[ "$trigger" == manual || "$trigger" == demo || "$trigger" == cron ]] || { echo 'Invalid trigger.' >&2; exit 2; }
[[ -z "$resume" || "$resume" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo 'Invalid resume run ID.' >&2; exit 2; }

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkfifo "$scratch/commands" "$scratch/results"
"$root/pdi/psql.sh" -XqAt -v ON_ERROR_STOP=1 < "$scratch/commands" > "$scratch/results" &
lock_pid=$!
# Keep this connection alive independently of Kitchen and release it on all exits.
exec 3>"$scratch/commands" 4<"$scratch/results"
trap 'exec 3>&- 4<&-; wait "$lock_pid" || true; rm -rf "$scratch"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
printf '%s\n' 'SELECT pg_try_advisory_lock(46621, 90);' >&3
read -r locked <&4
[[ "$locked" == t ]] || { echo 'J90 could not acquire the database lock. Retry after the active run.' >&2; exit 1; }

export FITPULSE_RUN_ID="${resume:-$(uuidgen | tr '[:upper:]' '[:lower:]')}"
export J90_RESUME=false J90_PUBLISH="$publish" J90_FIXTURES="$fixtures"
export J90_FOOD_CATEGORY="$category" J90_API_MAX_PAGES="$pages"
[[ -z "$resume" ]] || J90_RESUME=true
export J90_SETTINGS="$(printf '{"mode":"%s","fixtures":%s,"publish":%s,"food_category":"%s","api_max_pages":%s,"trigger":"%s"}' "$mode" "$fixtures" "$publish" "$category" "$pages" "$trigger")"
export J90_WAREHOUSE_SQL="$scratch/warehouse.sql"

# Keep the separate Spoon jobs and the atomic publication on the same SQL sources.
{
  cat "$root/sql/etl/J90_warehouse_begin.sql"
  for job in J06 J07 J08 J09 J10 J12; do
    printf "RAISE NOTICE '%s batch=%%', master_batch;\n" "$job"
    sed -E -e '/^BEGIN;$/d' -e '/^COMMIT;$/d' \
        -e 's/^SELECT (pg_advisory_xact_lock|etl\.lock_dwh_batch)\(/PERFORM \1(/' \
        "$root"/sql/etl/"${job}"_*.sql
    if [[ "$job" != J12 ]]; then
      printf "INSERT INTO etl.etl_log (batch_id,job_name,level,message) VALUES (master_batch,'%s','INFO','Completed');\n" "$job"
    fi
  done
  cat "$root/sql/etl/J90_finish.sql"
} > "$J90_WAREHOUSE_SQL"

# The generated configuration contains only SQL, paths and source metadata.
source "$root/pdi/master_sources.sh"
"$root/pdi/run_kitchen.sh" "$root/pdi/jobs/J90_master.kjb" 3>&- 4<&-
