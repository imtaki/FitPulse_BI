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
"$root/pdi/psql.sh" -XAt -v ON_ERROR_STOP=1 -c "SELECT 1 FROM etl.etl_batch WHERE batch_id = $batch" | grep -qx 1
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
export FITPULSE_FOOD_BODY="$scratch/body.json"

food_response() {
  if [[ "${FITPULSE_DB_BACKEND:-native}" == compose ]]; then
    docker compose -f "$root/compose.yaml" exec -T \
      -e "MONGO_DB=$MONGO_DB" -e "FITPULSE_FOOD_BATCH=$batch" \
      -e "FITPULSE_FOOD_EXPORT=${FITPULSE_FOOD_EXPORT:-}" -e "FITPULSE_FOOD_MODE=${FITPULSE_FOOD_MODE:-}" \
      -e "FITPULSE_FOOD_CATEGORY=${FITPULSE_FOOD_CATEGORY:-}" -e "FITPULSE_FOOD_PAGE=${FITPULSE_FOOD_PAGE:-}" \
      -e "FITPULSE_FOOD_STATUS=${FITPULSE_FOOD_STATUS:-}" -e FITPULSE_FOOD_BODY=/dev/stdin mongodb \
      sh -c 'exec mongosh --quiet --username "$MONGO_INITDB_ROOT_USERNAME" \
        --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin \
        --file /fitpulse-mongo/food_responses.js'
  else
    "${mongo[@]}" --file "$root/mongo/food_responses.js"
  fi
}

case "$job" in
J04)
  fixtures="${3:-true}"
  export FITPULSE_FOOD_MODE="$fixtures"
  export FITPULSE_FOOD_CATEGORY="${4:-Fruits}"
  limit="${5:-2}"
  [[ "$limit" =~ ^[1-9][0-9]?$ ]] || { echo "API_MAX_PAGES must be 1–99" >&2; exit 2; }
  if [[ "${FITPULSE_MANAGED:-0}" == 1 ]]; then
    "$root/pdi/psql.sh" -Xq -v ON_ERROR_STOP=1 -c \
      "DELETE FROM etl.api_audit WHERE batch_id=$batch AND source_name='usda'"
  fi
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
        status="$(printf '%s' "$USDA_API_KEY" | curl --disable --silent --get \
          --connect-timeout 10 --max-time 30 --retry 3 --retry-max-time 95 \
          --data-urlencode 'api_key@-' --data-urlencode "query=$FITPULSE_FOOD_CATEGORY" \
          --data-urlencode "pageNumber=$page" --data-urlencode 'pageSize=50' \
          --output "$FITPULSE_FOOD_BODY" --write-out '%{http_code}' \
          https://api.nal.usda.gov/fdc/v1/foods/search 2>/dev/null)" || {
          curl_status=$?
          if [[ "$curl_status" == 23 ]]; then
            echo 'USDA: could not write the response. Check free disk space and the temporary directory.' >&2
          else
            echo "USDA: request failed (curl exit $curl_status). Check network connectivity and retry." >&2
          fi
          exit 1
        }
        ;;
      *) echo "USE_FIXTURES must be true or false" >&2; exit 2 ;;
    esac
    export FITPULSE_FOOD_STATUS="$status"
    if page_result="$(food_response < "$FITPULSE_FOOD_BODY")"; then
      read -r next rows request_hash <<< "$page_result"
      if [[ "${FITPULSE_MANAGED:-0}" == 1 ]]; then
        "$root/pdi/psql.sh" -Xq -v ON_ERROR_STOP=1 -v batch="$batch" -v hash="$request_hash" \
          -v status="$status" -v page="$page" -v rows="$rows" <<'SQL'
INSERT INTO etl.api_audit (batch_id,source_name,request_hash,http_status,page_number,response_rows)
VALUES (:batch,'usda',:'hash',:status,:page,:rows);
SQL
      fi
      [[ "$next" == yes ]] || break
    else
      echo "Food response failed validation on page $page (HTTP $status)" >&2
      exit 1
    fi
  done
  ;;
J05)
  export FITPULSE_FOOD_EXPORT=1
  food_response </dev/null > "$scratch/food.csv"
  [[ -s "$scratch/food.csv" ]] || { echo "No successful food pages for batch $batch" >&2; exit 1; }
  {
    printf 'BEGIN;\nCREATE TEMP TABLE food_import (LIKE etl.food_response_documents INCLUDING DEFAULTS);\n'
    printf '%s\n' '\copy food_import FROM STDIN WITH (FORMAT csv)'
    cat "$scratch/food.csv"
    printf '%s\n' '\.'
    cat <<'SQL'
INSERT INTO etl.food_response_documents
SELECT i.* FROM food_import i
WHERE :managed = 0 OR EXISTS (SELECT FROM etl.api_audit a WHERE
  (a.batch_id,a.request_hash,a.page_number) = (i.batch_id,i.request_hash,i.page_number) AND a.source_name='usda')
ON CONFLICT (mongo_doc_id) DO UPDATE SET response_json = EXCLUDED.response_json,
  fetched_at = EXCLUDED.fetched_at;
SQL
    sed -e '/^BEGIN;$/d' -e '/^COMMIT;$/d' -e 's/${BATCH_ID}/'"$batch"'/g' "$root/sql/etl/J05_food_to_raw.sql"
    printf 'COMMIT;\n'
  } | "$root/pdi/psql.sh" -X -v ON_ERROR_STOP=1 -v managed="${FITPULSE_MANAGED:-0}"
  ;;
*) echo "Unknown food job: $job" >&2; exit 2 ;;
esac
