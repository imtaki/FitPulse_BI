BEGIN;
SELECT etl.lock_dwh_batch('${BATCH_ID}'::bigint);

-- Published batches retain their own facts when raw winners change in a later run.
DELETE FROM dwh.fact_workout WHERE batch_id = '${BATCH_ID}'::bigint;
DELETE FROM dwh.fact_daily_activity WHERE batch_id = '${BATCH_ID}'::bigint;
DELETE FROM dwh.fact_daily_sleep WHERE batch_id = '${BATCH_ID}'::bigint;
DELETE FROM dwh.fact_daily_heart_rate WHERE batch_id = '${BATCH_ID}'::bigint;
DELETE FROM dwh.fact_weight_log WHERE batch_id = '${BATCH_ID}'::bigint;
DELETE FROM dwh.fact_food_snapshot WHERE batch_id = '${BATCH_ID}'::bigint;

INSERT INTO dwh.fact_workout
SELECT '${BATCH_ID}'::bigint, r.natural_key, r.batch_id, r.source_file, 0,
       dwh.segment_key(r.age, r.gender, r.bmi, 'Not applicable'), t.workout_type_key,
       coalesce(m.exercise_key, 0),
       CASE lower(btrim(r.experience_level))
         WHEN '1' THEN 'Beginner' WHEN 'beginner' THEN 'Beginner'
         WHEN '2' THEN 'Intermediate' WHEN 'intermediate' THEN 'Intermediate'
         WHEN '3' THEN 'Advanced' WHEN 'advanced' THEN 'Advanced'
         ELSE 'Unknown' END,
       r.age, r.weight_kg, r.height_m, r.bmi, r.max_bpm, r.avg_bpm, r.resting_bpm,
       r.duration_minutes, r.calories_burned, r.is_statistical_outlier
FROM raw.gym_workout r
LEFT JOIN dwh.dim_workout_type t ON t.code = dwh.workout_type_code(r.workout_type)
LEFT JOIN dwh.gym_exercise_mapping m ON m.workout_source_key = r.natural_key
WHERE r.batch_id <= '${BATCH_ID}'::bigint;

-- Daily source observations have date precision. Resolve all three at UTC midnight.
INSERT INTO dwh.fact_daily_activity
SELECT '${BATCH_ID}'::bigint, r.user_id, dwh.date_key(r.activity_date), r.source_period, r.batch_id,
       p.profile_key, dwh.segment_key(NULL, NULL, p.bmi, dwh.activity_band(r.total_steps)),
       r.total_steps, r.total_distance, r.very_active_minutes, r.fairly_active_minutes,
       r.lightly_active_minutes, r.sedentary_minutes, r.calories
FROM raw.fitbit_daily_activity r
JOIN dwh.user_profile_version p ON p.profile_key =
  dwh.profile_at('${BATCH_ID}'::bigint, r.user_id, r.activity_date::timestamp AT TIME ZONE 'UTC')
WHERE r.batch_id <= '${BATCH_ID}'::bigint;

INSERT INTO dwh.fact_daily_sleep
SELECT '${BATCH_ID}'::bigint, r.user_id, dwh.date_key(r.sleep_date), r.source_period, r.batch_id,
       p.profile_key, p.segment_key, r.total_sleep_records, r.total_minutes_asleep, r.total_time_in_bed
FROM raw.fitbit_sleep_day r
JOIN dwh.user_profile_version p ON p.profile_key =
  dwh.profile_at('${BATCH_ID}'::bigint, r.user_id, r.sleep_date::timestamp AT TIME ZONE 'UTC')
WHERE r.batch_id <= '${BATCH_ID}'::bigint;

INSERT INTO dwh.fact_daily_heart_rate
SELECT '${BATCH_ID}'::bigint, r.user_id, dwh.date_key(r.hr_date), r.source_period, r.batch_id,
       p.profile_key, p.segment_key, r.avg_bpm, r.min_bpm, r.max_bpm, r.sample_count
FROM raw.fitbit_heartrate_daily r
JOIN dwh.user_profile_version p ON p.profile_key =
  dwh.profile_at('${BATCH_ID}'::bigint, r.user_id, r.hr_date::timestamp AT TIME ZONE 'UTC')
WHERE r.batch_id <= '${BATCH_ID}'::bigint;

INSERT INTO dwh.fact_weight_log
SELECT '${BATCH_ID}'::bigint, r.user_id, r.logged_at, dwh.date_key((r.logged_at AT TIME ZONE 'UTC')::date),
       r.source_period, r.batch_id, p.profile_key, p.segment_key, r.weight_kg, r.fat_pct, r.bmi,
       r.is_manual_report, r.log_id
FROM raw.fitbit_weight_log r
JOIN dwh.user_profile_version p ON p.profile_key =
  dwh.profile_at('${BATCH_ID}'::bigint, r.user_id, r.logged_at)
WHERE r.batch_id <= '${BATCH_ID}'::bigint;

INSERT INTO dwh.fact_food_snapshot
SELECT r.batch_id, r.request_hash, f.food_key, dwh.date_key((r.fetched_at AT TIME ZONE 'UTC')::date),
       r.fetched_at, r.mongo_doc_id, n.food_item_hash, n.nutrient_name, n.nutrient_unit, n.nutrient_amount
FROM raw.food_snapshot_item r
LEFT JOIN dwh.dim_food f ON (f.fdc_id, f.description, f.category) = (r.fdc_id, r.food_description, r.food_category)
LEFT JOIN raw.food_nutrition n ON (n.batch_id, n.request_hash, n.fdc_id) = (r.batch_id, r.request_hash, r.fdc_id)
WHERE r.batch_id = '${BATCH_ID}'::bigint;

DELETE FROM etl.etl_reconciliation WHERE batch_id = '${BATCH_ID}'::bigint
  AND source_name IN ('gym', 'fitbit/daily_activity', 'fitbit/sleep_day', 'fitbit/heartrate', 'fitbit/weight_log');

WITH batch AS (SELECT '${BATCH_ID}'::bigint AS id), staged AS (
  SELECT 'gym' AS source, 'gym_workout_raw' AS file_entity, count(*) AS rows
  FROM stage.gym_workout_raw, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'fitbit/daily_activity', 'fitbit_daily_activity_raw', count(*)
  FROM stage.fitbit_daily_activity_raw, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'fitbit/sleep_day', 'fitbit_sleep_day_raw', count(*)
  FROM stage.fitbit_sleep_day_raw, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'fitbit/heartrate', 'fitbit_heartrate_raw', count(*)
  FROM stage.fitbit_heartrate_raw, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'fitbit/weight_log', 'fitbit_weight_log_raw', count(*)
  FROM stage.fitbit_weight_log_raw, batch WHERE batch_id = batch.id
), rejected AS (
  SELECT 'gym' AS source, count(*) AS rows FROM raw.gym_workout_reject, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'fitbit/' || entity_name, count(*)
  FROM raw.fitbit_reject, batch WHERE batch_id = batch.id GROUP BY entity_name
), unreconciled_gym AS (
  SELECT 'gym' AS source, count(*) AS rows
  FROM stage.gym_workout_raw s JOIN batch ON s.batch_id = id
  WHERE NOT EXISTS (SELECT FROM raw.gym_workout_reject r WHERE (r.batch_id, r.stage_id) = (s.batch_id, s.stage_id))
    AND NOT EXISTS (
      SELECT FROM raw.gym_workout r WHERE r.batch_id <= id AND r.natural_key =
        etl.gym_workout_key(s.age,s.gender,s.weight_kg,s.height_m,s.workout_type,s.calories_burned,s.session_duration_hours)
    )
), fitbit_inputs AS (
  SELECT 'daily_activity' AS entity, stage_id, s.id AS user_id, source_period,
         etl.fitbit_timestamp(activity_date) AS event_time FROM stage.fitbit_daily_activity_raw s, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'sleep_day', stage_id, s.id, source_period, etl.fitbit_timestamp(sleep_day)
  FROM stage.fitbit_sleep_day_raw s, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'heartrate', stage_id, s.id, source_period, etl.fitbit_timestamp(time)
  FROM stage.fitbit_heartrate_raw s, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'weight_log', stage_id, s.id, source_period, etl.fitbit_timestamp(date)
  FROM stage.fitbit_weight_log_raw s, batch WHERE batch_id = batch.id
), unreconciled_fitbit AS (
  SELECT 'fitbit/' || s.entity AS source, count(*) AS rows
  FROM fitbit_inputs s CROSS JOIN batch
  WHERE NOT EXISTS (
    SELECT FROM raw.fitbit_reject r WHERE (r.batch_id, r.entity_name, r.stage_id) = (id, s.entity, s.stage_id)
  )
  AND NOT CASE s.entity
    WHEN 'daily_activity' THEN EXISTS (
      SELECT FROM raw.fitbit_daily_activity r WHERE (r.user_id, r.activity_date) = (s.user_id, s.event_time::date)
        AND r.batch_id <= id AND (r.source_period, r.batch_id) >= (s.source_period, id))
    WHEN 'sleep_day' THEN EXISTS (
      SELECT FROM raw.fitbit_sleep_day r WHERE (r.user_id, r.sleep_date) = (s.user_id, s.event_time::date)
        AND r.batch_id <= id AND (r.source_period, r.batch_id) >= (s.source_period, id))
    WHEN 'heartrate' THEN EXISTS (
      SELECT FROM raw.fitbit_heartrate_daily r WHERE (r.user_id, r.hr_date) = (s.user_id, s.event_time::date)
        AND r.batch_id <= id AND (r.source_period, r.batch_id) >= (s.source_period, id))
    WHEN 'weight_log' THEN EXISTS (
      SELECT FROM raw.fitbit_weight_log r WHERE (r.user_id, r.logged_at) = (s.user_id, s.event_time AT TIME ZONE 'UTC')
        AND r.batch_id <= id AND (r.source_period, r.batch_id) >= (s.source_period, id))
  END
  GROUP BY s.entity
), unreconciled AS (
  SELECT * FROM unreconciled_gym UNION ALL SELECT * FROM unreconciled_fitbit
), kept AS (
  SELECT 'gym' AS source, count(*) FILTER (WHERE batch_id = batch.id) AS input_raw,
         count(*) FILTER (WHERE batch_id = batch.id) AS represented, count(*) AS snapshot_raw,
         'Duplicate workout key within input or already in raw' AS reason
  FROM raw.gym_workout, batch WHERE batch_id <= id
  UNION ALL SELECT 'fitbit/daily_activity', count(*) FILTER (WHERE batch_id = batch.id),
    count(*) FILTER (WHERE batch_id = batch.id), count(*), 'Duplicate or superseded user/day'
  FROM raw.fitbit_daily_activity, batch WHERE batch_id <= id
  UNION ALL SELECT 'fitbit/sleep_day', count(*) FILTER (WHERE batch_id = batch.id),
    count(*) FILTER (WHERE batch_id = batch.id), count(*), 'Duplicate or superseded user/day'
  FROM raw.fitbit_sleep_day, batch WHERE batch_id <= id
  UNION ALL SELECT 'fitbit/heartrate', count(*) FILTER (WHERE batch_id = batch.id),
    coalesce(sum(sample_count) FILTER (WHERE batch_id = batch.id), 0), count(*),
    'Duplicate sample timestamp or samples from a superseded collection period'
  FROM raw.fitbit_heartrate_daily, batch WHERE batch_id <= id
  UNION ALL SELECT 'fitbit/weight_log', count(*) FILTER (WHERE batch_id = batch.id),
    count(*) FILTER (WHERE batch_id = batch.id), count(*), 'Duplicate or superseded user/timestamp'
  FROM raw.fitbit_weight_log, batch WHERE batch_id <= id
), facts AS (
  SELECT 'gym' AS source, count(*) FILTER (WHERE source_batch_id = id) AS input_dwh, count(*) AS snapshot_dwh
  FROM dwh.fact_workout, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'fitbit/daily_activity', count(*) FILTER (WHERE source_batch_id = id), count(*)
  FROM dwh.fact_daily_activity, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'fitbit/sleep_day', count(*) FILTER (WHERE source_batch_id = id), count(*)
  FROM dwh.fact_daily_sleep, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'fitbit/heartrate', count(*) FILTER (WHERE source_batch_id = id), count(*)
  FROM dwh.fact_daily_heart_rate, batch WHERE batch_id = batch.id
  UNION ALL SELECT 'fitbit/weight_log', count(*) FILTER (WHERE source_batch_id = id), count(*)
  FROM dwh.fact_weight_log, batch WHERE batch_id = batch.id
), files AS (
  SELECT source_name, sum(source_rows) AS rows, bool_and(status = 'loaded') AS loaded
  FROM etl.source_file, batch WHERE batch_id = batch.id GROUP BY source_name
)
INSERT INTO etl.etl_reconciliation
  (batch_id, source_name, source_count, stage_count, raw_count, dwh_count, reject_count, represented_count,
   excluded_count, exclusion_reason, unaccounted_count, snapshot_raw_count, snapshot_dwh_count, status)
SELECT id, staged.source, files.rows, staged.rows, input_raw, input_dwh, coalesce(rejected.rows, 0), represented,
       greatest(staged.rows - coalesce(rejected.rows, 0) - represented - coalesce(unreconciled.rows, 0), 0),
       kept.reason, coalesce(unreconciled.rows, 0), snapshot_raw, snapshot_dwh,
       CASE WHEN (files.rows IS NOT NULL AND (files.rows <> staged.rows OR NOT files.loaded))
                  OR coalesce(unreconciled.rows, 0) > 0 OR staged.rows < coalesce(rejected.rows, 0) + represented
                  OR input_raw <> input_dwh OR snapshot_raw <> snapshot_dwh THEN 'mismatch'
            WHEN staged.rows > coalesce(rejected.rows, 0) + represented THEN 'warning'
            ELSE 'matched' END
FROM batch CROSS JOIN staged
JOIN kept USING (source) JOIN facts USING (source) LEFT JOIN rejected USING (source)
LEFT JOIN unreconciled USING (source)
LEFT JOIN files ON files.source_name = staged.file_entity;

COMMIT;
