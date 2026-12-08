# Sourced by run_kitchen.sh for CSV source jobs.
source_job="${1##*/}"
shift
batch=
period=period1
fixtures=true
for argument in "$@"; do
  case "$argument" in
    -param:BATCH_ID=*) batch="${argument#*=}" ;;
    -param:SOURCE_PERIOD=*) period="${argument#*=}" ;;
    -param:USE_FIXTURES=*) fixtures="${argument#*=}" ;;
  esac
done
[[ "$batch" =~ ^[1-9][0-9]{0,17}$ ]] || { echo "A positive -param:BATCH_ID is required" >&2; exit 2; }
[[ "$fixtures" == true || "$fixtures" == false ]] || { echo "Invalid USE_FIXTURES" >&2; exit 2; }
export PGHOST="${POSTGRES_HOST:-localhost}" PGPORT="${POSTGRES_PORT:-5432}"
export PGDATABASE="${POSTGRES_DB:-fitpulse}" PGUSER="${POSTGRES_USER:-fitpulse}" PGPASSWORD="${POSTGRES_PASSWORD:-}"
psql_run=("$ROOT_DIR/pdi/psql.sh" -XAt -v ON_ERROR_STOP=1)
run_id="$("${psql_run[@]}" -c "SELECT run_id FROM etl.etl_batch WHERE batch_id = $batch")"
[[ -n "$run_id" ]] || { echo "Unknown batch $batch" >&2; exit 2; }
stage_args=("-param:BATCH_ID=$batch" "-param:RUN_ID=$run_id" "-param:USE_FIXTURES=$fixtures")
stage_files=()
stage_tables=()
stage_hashes=()
stage_counts=()
source_root="${FITPULSE_SOURCE_DIR:-data/raw}"
[[ "$source_root" == /* ]] || source_root="$ROOT_DIR/$source_root"

register_source() {
  local key="$1" source="$2" sample="$3" table="$4" metadata hash count hash_key
  metadata="$(python3 "$ROOT_DIR/scripts/source_csv_metadata.py" "$source" "$ROOT_DIR/data/samples/$sample")"
  read -r hash count <<< "$metadata"
  hash_key="${key%_FILE}_SHA256"
  stage_args+=("-param:$key=$source" "-param:$hash_key=$hash")
  stage_files+=("$source")
  stage_tables+=("$table")
  stage_hashes+=("$hash")
  stage_counts+=("$count")
}
case "$source_job" in
  J01_*)
    file="$source_root/gym/gym_members_exercise_tracking.csv"
    [[ "$fixtures" == false ]] || file="$ROOT_DIR/data/samples/gym_members_exercise.csv"
    register_source SOURCE_FILE "$file" gym_members_exercise.csv gym_workout_raw
    ;;
  J03_*)
    file="$source_root/exercise/megaGymDataset.csv"
    [[ "$fixtures" == false ]] || file="$ROOT_DIR/data/samples/exercise_catalog.csv"
    register_source SOURCE_FILE "$file" exercise_catalog.csv exercise_catalog_raw
    ;;
  J02_*)
    case "$period" in
      period1) range='3.12.16-4.11.16'; activity=fitbit_p1_daily_activity.csv ;;
      period2) range='4.12.16-5.12.16'; activity=fitbit_p2_daily_activity.csv ;;
      *) echo "Invalid SOURCE_PERIOD" >&2; exit 2 ;;
    esac
    stage_args+=("-param:SOURCE_PERIOD=$period")
    directory="$source_root/fitbit/mturkfitbit_export_$range/Fitabase Data $range"
    fitbit_source() {
      local entity="$1" filename="$2" sample="$3" table="$4" path="$directory/$2"
      [[ "$fixtures" == false ]] || path="$ROOT_DIR/data/samples/$sample"
      register_source "FITBIT_${entity}_FILE" "$path" "$sample" "$table"
    }
    fitbit_source DAILY_ACTIVITY dailyActivity_merged.csv "$activity" fitbit_daily_activity_raw
    # The first full export has no daily sleep summary.
    if [[ "$fixtures" == true || "$period" == period2 || -f "$directory/sleepDay_merged.csv" ]]; then
      fitbit_source SLEEP_DAY sleepDay_merged.csv fitbit_sleep_day.csv fitbit_sleep_day_raw
    else
      empty_sleep="$(mktemp)"
      trap 'rm -f "$empty_sleep"' EXIT
      head -n 1 "$ROOT_DIR/data/samples/fitbit_sleep_day.csv" > "$empty_sleep"
      register_source FITBIT_SLEEP_DAY_FILE "$empty_sleep" fitbit_sleep_day.csv fitbit_sleep_day_raw
    fi
    fitbit_source HEARTRATE heartrate_seconds_merged.csv fitbit_heartrate.csv fitbit_heartrate_raw
    fitbit_source WEIGHT_LOG weightLogInfo_merged.csv fitbit_weight_log.csv fitbit_weight_log_raw
    ;;
esac

stage_period=
[[ "$source_job" != J02_* ]] || stage_period="$period"
# Retain a completed stage snapshot so its row IDs remain stable across replays.
completed=0
for i in "${!stage_tables[@]}"; do
  existing="$("${psql_run[@]}" -v batch="$batch" -v source="${stage_tables[i]}" \
    -v period="$stage_period" -v hash="${stage_hashes[i]}" <<'SQL'
SELECT CASE WHEN bool_or(content_hash <> :'hash') THEN 'changed'
            WHEN bool_or(content_hash = :'hash') THEN 'same' ELSE 'missing' END
FROM etl.source_file WHERE batch_id=:batch AND source_name=:'source'
  AND source_period=:'period' AND status='loaded';
SQL
)"
  case "$existing" in
    changed) echo "Source changed for a completed batch. Use a new BATCH_ID." >&2; exit 2 ;;
    same) completed=$((completed + 1)) ;;
  esac
done
if [[ "$completed" == "${#stage_tables[@]}" ]]; then
  echo "Source files already staged for batch $batch"
  exit 0
fi

# Reset only the current batch and period before replaying a stage job.
for table in "${stage_tables[@]}"; do
  [[ "${FITPULSE_MANAGED:-}" != 1 ]] || break
  filter="batch_id = $batch"
  [[ "$stage_period" == "" ]] || filter="$filter AND source_period = '$stage_period'"
  "${psql_run[@]}" -c "DELETE FROM stage.$table WHERE $filter" >/dev/null
done

record_stage() {
  local failed=0 job_status="$1"
  local -a actual_counts=()
  for i in "${!stage_tables[@]}"; do
    filter="batch_id = $batch"
    [[ "$stage_period" == "" ]] || filter="$filter AND source_period = '$stage_period'"
    count="$("${psql_run[@]}" -c "SELECT count(*) FROM stage.${stage_tables[i]} WHERE $filter")"
    actual_counts+=("$count")
    [[ "$count" == "${stage_counts[i]}" ]] || job_status=1
  done
  for i in "${!stage_tables[@]}"; do
    filter="batch_id = $batch"
    [[ "$stage_period" == "" ]] || filter="$filter AND source_period = '$stage_period'"
    count="${actual_counts[i]}"
    status=loaded
    [[ "$job_status" == 0 ]] || status=failed
    "${psql_run[@]}" -v batch="$batch" -v run="$run_id" -v source="${stage_tables[i]}" \
      -v period="$stage_period" -v path="${stage_files[i]}" -v hash="${stage_hashes[i]}" \
      -v expected="${stage_counts[i]}" -v actual="$count" -v status="$status" \
      -v managed="${FITPULSE_MANAGED:-0}" <<'SQL' >/dev/null
INSERT INTO etl.source_file (batch_id,run_id,source_name,source_period,source_path,content_hash,source_rows,staged_rows,status)
VALUES (:batch, :'run', :'source', :'period', :'path', :'hash', :expected, :actual, :'status')
ON CONFLICT (batch_id,source_name,source_period,source_path,content_hash)
DO UPDATE SET source_rows=EXCLUDED.source_rows, staged_rows=EXCLUDED.staged_rows, status=EXCLUDED.status;
INSERT INTO etl.etl_watermark (source_name,watermark_key,watermark_value,batch_id)
SELECT :'source', :'period', :'hash', :batch
WHERE :'period' <> '' AND :'status' = 'loaded' AND :managed = 0
ON CONFLICT (source_name,watermark_key) DO UPDATE SET watermark_value=EXCLUDED.watermark_value,
  batch_id=EXCLUDED.batch_id,updated_at=now()
WHERE etl.etl_watermark.batch_id <= EXCLUDED.batch_id;
SQL
    [[ "$status" == loaded ]] || failed=1
  done
  return "$failed"
}
