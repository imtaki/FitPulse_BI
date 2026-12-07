#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
job="${1:?Use J04 or J05}"
batch="${2:?A batch ID is required}"
[[ "$batch" =~ ^[1-9][0-9]{0,17}$ ]] || { echo "Invalid batch ID" >&2; exit 2; }
export FITPULSE_FOOD_BATCH="$batch"
mongo=(mongosh --quiet --host "${MONGO_HOST:-localhost}" --port "${MONGO_PORT:-27017}")
if [[ -n "${MONGO_INITDB_ROOT_USERNAME:-}" ]]; then
  mongo+=(--username "$MONGO_INITDB_ROOT_USERNAME" --password "${MONGO_INITDB_ROOT_PASSWORD:?}" --authenticationDatabase admin)
fi
export MONGO_DB="${MONGO_DB:-fitpulse}"
export PGHOST="${POSTGRES_HOST:-localhost}" PGPORT="${POSTGRES_PORT:-5432}"
export PGDATABASE="${POSTGRES_DB:-fitpulse}" PGUSER="${POSTGRES_USER:-fitpulse}" PGPASSWORD="${POSTGRES_PASSWORD:-}"
psql -XAt -v ON_ERROR_STOP=1 -c "SELECT 1 FROM etl.etl_batch WHERE batch_id = $batch" | grep -qx 1
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
export FITPULSE_FOOD_BODY="$scratch/body.json"

case "$job" in
J04)
  fixtures="${3:-true}"
  export FITPULSE_FOOD_MODE="$fixtures"
  export FITPULSE_FOOD_CATEGORY="${4:-Fruits}"
  limit="${5:-2}"
  [[ "$limit" =~ ^[1-9][0-9]?$ ]] || { echo "API_MAX_PAGES must be 1–99" >&2; exit 2; }
  for ((page=1; page<=limit; page++)); do
    export FITPULSE_FOOD_PAGE="$page"
    status=200
    case "$fixtures" in
      true)
        cp "${FOOD_FIXTURE_DIR:-$root/data/samples}/food_api_page$page.json" "$FITPULSE_FOOD_BODY"
        ;;
      false)
        : "${USDA_API_KEY:?Set USDA_API_KEY for live requests}"
        # curl reads the key from stdin so it is absent from the command line.
        status="$(printf '%s' "$USDA_API_KEY" | curl --silent --show-error --get \
          --connect-timeout 10 --max-time 30 --retry 3 --retry-max-time 95 \
          --data-urlencode 'api_key@-' --data-urlencode "query=$FITPULSE_FOOD_CATEGORY" \
          --data-urlencode "pageNumber=$page" --data-urlencode 'pageSize=50' \
          --output "$FITPULSE_FOOD_BODY" --write-out '%{http_code}' \
          https://api.nal.usda.gov/fdc/v1/foods/search)"
        ;;
      *) echo "USE_FIXTURES must be true or false" >&2; exit 2 ;;
    esac
    export FITPULSE_FOOD_STATUS="$status"
    if next="$("${mongo[@]}" --file "$root/mongo/food_responses.js")"; then
      [[ "$next" == yes ]] || break
    else
      echo "Food response failed validation on page $page (HTTP $status)" >&2
      exit 1
    fi
  done
  ;;
J05)
  export FITPULSE_FOOD_EXPORT=1
  "${mongo[@]}" --file "$root/mongo/food_responses.js" > "$scratch/food.csv"
  [[ -s "$scratch/food.csv" ]] || { echo "No successful food pages for batch $batch" >&2; exit 1; }
  {
    printf 'BEGIN;\nCREATE TEMP TABLE food_import (LIKE etl.food_response_documents INCLUDING DEFAULTS);\n'
    printf '%s\n' '\copy food_import FROM STDIN WITH (FORMAT csv)'
    cat "$scratch/food.csv"
    printf '%s\n' '\.'
    cat <<'SQL'
INSERT INTO etl.food_response_documents SELECT * FROM food_import
ON CONFLICT (mongo_doc_id) DO UPDATE SET response_json = EXCLUDED.response_json,
  fetched_at = EXCLUDED.fetched_at;
SQL
    sed -e '/^BEGIN;$/d' -e '/^COMMIT;$/d' -e 's/${BATCH_ID}/'"$batch"'/g' "$root/sql/etl/J05_food_to_raw.sql"
    printf 'COMMIT;\n'
  } | psql -X -v ON_ERROR_STOP=1
  ;;
*) echo "Unknown food job: $job" >&2; exit 2 ;;
esac
