# Prepare source contracts before Kitchen; PDI performs every CSV landing.
source_root="${FITPULSE_SOURCE_DIR:-$root/data/raw}"
[[ "$source_root" == /* ]] || source_root="$root/$source_root"
export J90_SOURCE_MANIFEST='[]'

source_contract() {
  local phase="$1" file="$2" sample="$3" table="$4" hash source_header sample_header
  if [[ "$fixtures" == true ]]; then file="$root/data/samples/$sample"; fi
  source_header="$(head -n 1 "$file")"
  sample_header="$(head -n 1 "$root/data/samples/$sample")"
  source_header="${source_header#$'\xef\xbb\xbf'}"
  [[ "${source_header%$'\r'}" == "${sample_header%$'\r'}" ]] || {
    printf 'Unexpected CSV header in %s\n' "$file" >&2
    return 1
  }
  hash="$(shasum -a 256 < "$file")"
  hash="${hash%% *}"
  J90_SOURCE_MANIFEST="$(jq -c --arg phase "$phase" --arg source "$table" --arg path "$file" \
    --arg hash "$hash" '. + [{phase:$phase, source:$source, path:$path, hash:$hash}]' <<< "$J90_SOURCE_MANIFEST")"
}

source_contract J01 "$source_root/gym/gym_members_exercise_tracking.csv" gym_members_exercise.csv gym_workout_raw
source_contract J03 "$source_root/exercise/megaGymDataset.csv" exercise_catalog.csv exercise_catalog_raw
for period in 1 2; do
  range='3.12.16-4.11.16'
  [[ "$period" == 1 ]] || range='4.12.16-5.12.16'
  directory="$source_root/fitbit/mturkfitbit_export_$range/Fitabase Data $range"
  sleep_file="$directory/sleepDay_merged.csv"
  if [[ "$fixtures" == false && "$period" == 1 && ! -f "$sleep_file" ]]; then
    sleep_file="$scratch/sleepDay_merged.csv"
    head -n 1 "$root/data/samples/fitbit_sleep_day.csv" > "$sleep_file"
  fi
  phase="J02_period$period"
  source_contract "$phase" "$directory/dailyActivity_merged.csv" "fitbit_p${period}_daily_activity.csv" fitbit_daily_activity_raw
  source_contract "$phase" "$sleep_file" fitbit_sleep_day.csv fitbit_sleep_day_raw
  source_contract "$phase" "$directory/heartrate_seconds_merged.csv" fitbit_heartrate.csv fitbit_heartrate_raw
  source_contract "$phase" "$directory/weightLogInfo_merged.csv" fitbit_weight_log.csv fitbit_weight_log_raw
done
# Hex keeps user-selected source paths out of SQL string literal interpretation.
export J90_SOURCE_MANIFEST_HEX="$(printf %s "$J90_SOURCE_MANIFEST" | xxd -p | tr -d '\n')"
