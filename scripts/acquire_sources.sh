#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

validate_fixtures() {
  python3 - "$ROOT_DIR" <<'PY'
import csv, json, sys
from pathlib import Path
root=Path(sys.argv[1])
expected={
'data/samples/gym_members_exercise.csv':['Age','Gender','Weight (kg)','Height (m)','Max_BPM','Avg_BPM','Resting_BPM','Session_Duration (hours)','Calories_Burned','Workout_Type','Fat_Percentage','Water_Intake (liters)','Workout_Frequency (days/week)','Experience_Level','BMI'],
'data/samples/fitbit_p1_daily_activity.csv':['Id','ActivityDate','TotalSteps','TotalDistance','TrackerDistance','LoggedActivitiesDistance','VeryActiveDistance','ModeratelyActiveDistance','LightActiveDistance','SedentaryActiveDistance','VeryActiveMinutes','FairlyActiveMinutes','LightlyActiveMinutes','SedentaryMinutes','Calories'],
'data/samples/fitbit_p2_daily_activity.csv':['Id','ActivityDate','TotalSteps','TotalDistance','TrackerDistance','LoggedActivitiesDistance','VeryActiveDistance','ModeratelyActiveDistance','LightActiveDistance','SedentaryActiveDistance','VeryActiveMinutes','FairlyActiveMinutes','LightlyActiveMinutes','SedentaryMinutes','Calories'],
'data/samples/fitbit_sleep_day.csv':['Id','SleepDay','TotalSleepRecords','TotalMinutesAsleep','TotalTimeInBed'],
'data/samples/fitbit_heartrate.csv':['Id','Time','Value'],
'data/samples/fitbit_weight_log.csv':['Id','Date','WeightKg','WeightPounds','Fat','BMI','IsManualReport','LogId'],
'data/samples/exercise_catalog.csv':['','Title','Desc','Type','BodyPart','Equipment','Level','Rating','RatingDesc']}
for name, header in expected.items():
  path=root/name
  with path.open(newline='',encoding='utf-8-sig') as stream:
    actual=next(csv.reader(stream),None)
  if actual != header:
    raise SystemExit(f'SCHEMA MISMATCH {name}: expected {header!r}, found {actual!r}')
for name in ['food_api_page1.json','food_api_page2.json']:
  json.loads((root/'data/samples'/name).read_text())
try:
  json.loads((root/'data/samples/food_api_malformed.json').read_text())
except json.JSONDecodeError:
  pass
else:
  raise SystemExit('Malformed JSON fixture unexpectedly parses')
print('Offline fixture schemas and JSON cases passed.')
PY
}

if [[ "${1:-}" != "--apply" ]]; then validate_fixtures; echo '[dry-run] Add --apply to acquire full source data.'; exit 0; fi
: "${KAGGLE_USERNAME:?Set KAGGLE_USERNAME in the environment or manually place the Kaggle CSVs under data/raw}"
: "${KAGGLE_KEY:?Set KAGGLE_KEY in the environment or manually place the Kaggle CSVs under data/raw}"
mkdir -p "$ROOT_DIR/data/raw/gym" "$ROOT_DIR/data/raw/fitbit" "$ROOT_DIR/data/raw/exercise"
fetch_kaggle() {
  local slug="$1" destination="$2" archive="$3"
  curl --fail --silent --show-error --location --user "$KAGGLE_USERNAME:$KAGGLE_KEY" "https://www.kaggle.com/api/v1/datasets/download/$slug" --output "$archive"
  unzip -oq "$archive" -d "$destination"
  rm -f "$archive"
}
fetch_kaggle valakhorasani/gym-members-exercise-dataset "$ROOT_DIR/data/raw/gym" "$ROOT_DIR/data/raw/gym.zip"
fetch_kaggle arashnic/fitbit "$ROOT_DIR/data/raw/fitbit" "$ROOT_DIR/data/raw/fitbit.zip"
fetch_kaggle niharika41298/gym-exercise-data "$ROOT_DIR/data/raw/exercise" "$ROOT_DIR/data/raw/exercise.zip"
python3 "$ROOT_DIR/scripts/record_source_manifest.py" "$ROOT_DIR/data/raw"
