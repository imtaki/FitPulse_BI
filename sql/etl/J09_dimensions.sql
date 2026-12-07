BEGIN;
SELECT etl.lock_dwh_batch('${BATCH_ID}'::bigint);

WITH event_dates AS (
  SELECT activity_date AS day FROM raw.fitbit_daily_activity WHERE batch_id <= '${BATCH_ID}'::bigint
  UNION ALL SELECT sleep_date FROM raw.fitbit_sleep_day WHERE batch_id <= '${BATCH_ID}'::bigint
  UNION ALL SELECT hr_date FROM raw.fitbit_heartrate_daily WHERE batch_id <= '${BATCH_ID}'::bigint
  UNION ALL SELECT (logged_at AT TIME ZONE 'UTC')::date FROM raw.fitbit_weight_log WHERE batch_id <= '${BATCH_ID}'::bigint
  UNION ALL SELECT (fetched_at AT TIME ZONE 'UTC')::date FROM raw.food_snapshot_item WHERE batch_id = '${BATCH_ID}'::bigint
), bounds AS (
  SELECT date_trunc('year', min(day)::timestamp) AS first_day,
         date_trunc('year', max(day)::timestamp) + interval '1 year - 1 day' AS last_day
  FROM event_dates
)
INSERT INTO dwh.dim_date
SELECT dwh.date_key(day::date), day::date, extract(isoyear FROM day),
       extract(week FROM day), extract(month FROM day), extract(isodow FROM day)
FROM bounds CROSS JOIN LATERAL generate_series(first_day, last_day, interval '1 day') AS calendar(day)
ON CONFLICT DO NOTHING;

INSERT INTO dwh.dim_workout_type (code, label)
SELECT code, CASE WHEN code = 'hiit' THEN 'HIIT' ELSE initcap(code) END
FROM (SELECT DISTINCT dwh.workout_type_code(workout_type) AS code
      FROM raw.gym_workout WHERE batch_id <= '${BATCH_ID}'::bigint) AS workout_types
ON CONFLICT (code) DO NOTHING;

INSERT INTO dwh.dim_exercise (source_key, source_batch_id, source_row_id, title,
                             exercise_type, body_part, equipment, difficulty, rating)
SELECT exercise_key, batch_id, source_row_id, title_canonical,
       exercise_type, body_part, equipment, difficulty, rating
FROM raw.exercise_catalog WHERE batch_id <= '${BATCH_ID}'::bigint
ON CONFLICT (source_key) DO NOTHING;

INSERT INTO dwh.dim_food (fdc_id, description, category, first_source_batch_id, first_mongo_doc_id)
SELECT DISTINCT ON (fdc_id, food_description, food_category)
       fdc_id, food_description, food_category, batch_id, mongo_doc_id
FROM raw.food_snapshot_item WHERE batch_id = '${BATCH_ID}'::bigint
ORDER BY fdc_id, food_description, food_category, fetched_at, mongo_doc_id
ON CONFLICT (fdc_id, description, category) DO NOTHING;

CREATE TEMP TABLE profile_changes ON COMMIT DROP AS
WITH observations AS (
  SELECT w.*, lag(weight_kg) OVER history AS previous_weight, lag(bmi) OVER history AS previous_bmi
  FROM raw.fitbit_weight_log w
  WHERE batch_id <= '${BATCH_ID}'::bigint
  WINDOW history AS (PARTITION BY user_id ORDER BY logged_at)
)
SELECT * FROM observations
WHERE (weight_kg, bmi) IS DISTINCT FROM (previous_weight, previous_bmi);

INSERT INTO dwh.user_profile_version (user_id, valid_from, weight_kg, bmi, segment_key)
SELECT user_id, logged_at, weight_kg, bmi, dwh.segment_key(NULL, NULL, bmi, 'Unknown')
FROM profile_changes
ON CONFLICT (user_id, valid_from, weight_kg, bmi) DO NOTHING;

DELETE FROM dwh.user_profile_batch WHERE batch_id = '${BATCH_ID}'::bigint;
INSERT INTO dwh.user_profile_batch
SELECT '${BATCH_ID}'::bigint, c.user_id, c.logged_at, v.profile_key, c.batch_id, c.source_period, c.log_id
FROM profile_changes c
JOIN dwh.user_profile_version v ON v.user_id = c.user_id AND v.valid_from = c.logged_at
  AND v.weight_kg = c.weight_kg AND v.bmi IS NOT DISTINCT FROM c.bmi;

COMMIT;
