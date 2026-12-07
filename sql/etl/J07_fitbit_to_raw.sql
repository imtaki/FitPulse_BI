BEGIN;

SELECT pg_advisory_xact_lock(hashtext('fitbit_raw'));

WITH parsed AS (
  SELECT s.*, etl.fitbit_timestamp(s.activity_date) AS event_time,
         etl.source_integer(s.total_steps) AS total_steps_value,
         etl.source_number(s.total_distance) AS total_distance_value,
         etl.source_integer(s.very_active_minutes) AS very_active_minutes_value,
         etl.source_integer(s.fairly_active_minutes) AS fairly_active_minutes_value,
         etl.source_integer(s.lightly_active_minutes) AS lightly_active_minutes_value,
         etl.source_integer(s.sedentary_minutes) AS sedentary_minutes_value,
         etl.source_integer(s.calories) AS calories_value
  FROM stage.fitbit_daily_activity_raw AS s
  WHERE batch_id = '${BATCH_ID}'::bigint
), checked AS (
  SELECT *, (nullif(trim(id),'') IS NOT NULL AND event_time IS NOT NULL AND total_steps_value BETWEEN 0 AND 2147483647 AND total_distance_value BETWEEN 0 AND 99999.999 AND very_active_minutes_value BETWEEN 0 AND 1440 AND fairly_active_minutes_value BETWEEN 0 AND 1440 AND lightly_active_minutes_value BETWEEN 0 AND 1440 AND sedentary_minutes_value BETWEEN 0 AND 1440 AND calories_value >= 0) IS TRUE AS valid
  FROM parsed
), rejected AS (
  INSERT INTO raw.fitbit_reject (batch_id, entity_name, stage_id, reason_code, raw_payload)
  SELECT batch_id, 'daily_activity', stage_id, 'INVALID_DAILY_ACTIVITY', to_jsonb(checked)
  FROM checked WHERE NOT valid
  ON CONFLICT (batch_id, entity_name, stage_id) DO NOTHING
),
chosen AS (
  SELECT DISTINCT ON (id, event_time::date) *, event_time::date AS event_key
  FROM checked WHERE valid ORDER BY id, event_time::date, source_period DESC, stage_id DESC
)
INSERT INTO raw.fitbit_daily_activity (user_id, activity_date, source_period, batch_id, total_steps, total_distance, very_active_minutes, fairly_active_minutes, lightly_active_minutes, sedentary_minutes, calories)
SELECT id, event_key, source_period, batch_id, total_steps_value, total_distance_value, very_active_minutes_value, fairly_active_minutes_value, lightly_active_minutes_value, sedentary_minutes_value, calories_value FROM chosen
ON CONFLICT (user_id, activity_date) DO UPDATE
SET source_period = EXCLUDED.source_period, batch_id = EXCLUDED.batch_id,
    total_steps = EXCLUDED.total_steps,
    total_distance = EXCLUDED.total_distance,
    very_active_minutes = EXCLUDED.very_active_minutes,
    fairly_active_minutes = EXCLUDED.fairly_active_minutes,
    lightly_active_minutes = EXCLUDED.lightly_active_minutes,
    sedentary_minutes = EXCLUDED.sedentary_minutes,
    calories = EXCLUDED.calories,
    loaded_at = now()
WHERE (EXCLUDED.source_period, EXCLUDED.batch_id) >=
      (raw.fitbit_daily_activity.source_period, raw.fitbit_daily_activity.batch_id);


DELETE FROM etl.etl_reconciliation WHERE batch_id = '${BATCH_ID}'::bigint AND source_name = 'fitbit/daily_activity';
INSERT INTO etl.etl_reconciliation (batch_id, source_name, stage_count, raw_count, reject_count, status)
SELECT '${BATCH_ID}'::bigint, 'fitbit/daily_activity',
       (SELECT count(*) FROM stage.fitbit_daily_activity_raw WHERE batch_id = '${BATCH_ID}'::bigint),
       (SELECT count(*) FROM raw.fitbit_daily_activity WHERE batch_id = '${BATCH_ID}'::bigint),
       (SELECT count(*) FROM raw.fitbit_reject WHERE batch_id = '${BATCH_ID}'::bigint AND entity_name = 'daily_activity'),
       'matched';


WITH parsed AS (
  SELECT s.*, etl.fitbit_timestamp(s.sleep_day) AS event_time,
         etl.source_integer(s.total_sleep_records) AS total_sleep_records_value,
         etl.source_integer(s.total_minutes_asleep) AS total_minutes_asleep_value,
         etl.source_integer(s.total_time_in_bed) AS total_time_in_bed_value
  FROM stage.fitbit_sleep_day_raw AS s
  WHERE batch_id = '${BATCH_ID}'::bigint
), checked AS (
  SELECT *, (nullif(trim(id),'') IS NOT NULL AND event_time IS NOT NULL AND total_sleep_records_value >= 0 AND total_minutes_asleep_value >= 0 AND total_time_in_bed_value >= 0 AND total_minutes_asleep_value <= total_time_in_bed_value) IS TRUE AS valid
  FROM parsed
), rejected AS (
  INSERT INTO raw.fitbit_reject (batch_id, entity_name, stage_id, reason_code, raw_payload)
  SELECT batch_id, 'sleep_day', stage_id, 'INVALID_SLEEP_DAY', to_jsonb(checked)
  FROM checked WHERE NOT valid
  ON CONFLICT (batch_id, entity_name, stage_id) DO NOTHING
),
chosen AS (
  SELECT DISTINCT ON (id, event_time::date) *, event_time::date AS event_key
  FROM checked WHERE valid ORDER BY id, event_time::date, source_period DESC, stage_id DESC
)
INSERT INTO raw.fitbit_sleep_day (user_id, sleep_date, source_period, batch_id, total_sleep_records, total_minutes_asleep, total_time_in_bed)
SELECT id, event_key, source_period, batch_id, total_sleep_records_value, total_minutes_asleep_value, total_time_in_bed_value FROM chosen
ON CONFLICT (user_id, sleep_date) DO UPDATE
SET source_period = EXCLUDED.source_period, batch_id = EXCLUDED.batch_id,
    total_sleep_records = EXCLUDED.total_sleep_records,
    total_minutes_asleep = EXCLUDED.total_minutes_asleep,
    total_time_in_bed = EXCLUDED.total_time_in_bed,
    loaded_at = now()
WHERE (EXCLUDED.source_period, EXCLUDED.batch_id) >=
      (raw.fitbit_sleep_day.source_period, raw.fitbit_sleep_day.batch_id);


DELETE FROM etl.etl_reconciliation WHERE batch_id = '${BATCH_ID}'::bigint AND source_name = 'fitbit/sleep_day';
INSERT INTO etl.etl_reconciliation (batch_id, source_name, stage_count, raw_count, reject_count, status)
SELECT '${BATCH_ID}'::bigint, 'fitbit/sleep_day',
       (SELECT count(*) FROM stage.fitbit_sleep_day_raw WHERE batch_id = '${BATCH_ID}'::bigint),
       (SELECT count(*) FROM raw.fitbit_sleep_day WHERE batch_id = '${BATCH_ID}'::bigint),
       (SELECT count(*) FROM raw.fitbit_reject WHERE batch_id = '${BATCH_ID}'::bigint AND entity_name = 'sleep_day'),
       'matched';


WITH parsed AS (
  SELECT s.*, etl.fitbit_timestamp(s.time) AS event_time,
         etl.source_integer(s.value) AS value_value
  FROM stage.fitbit_heartrate_raw AS s
  WHERE batch_id = '${BATCH_ID}'::bigint
), checked AS (
  SELECT *, (nullif(trim(id),'') IS NOT NULL AND event_time IS NOT NULL AND value_value BETWEEN 30 AND 220) IS TRUE AS valid
  FROM parsed
), rejected AS (
  INSERT INTO raw.fitbit_reject (batch_id, entity_name, stage_id, reason_code, raw_payload)
  SELECT batch_id, 'heartrate', stage_id, 'INVALID_HEARTRATE', to_jsonb(checked)
  FROM checked WHERE NOT valid
  ON CONFLICT (batch_id, entity_name, stage_id) DO NOTHING
),
samples AS (
  SELECT DISTINCT ON (id, source_period, event_time) *
  FROM checked WHERE valid ORDER BY id, source_period, event_time, stage_id DESC
), daily AS (
  SELECT id, event_time::date AS event_key, source_period, batch_id,
         avg(value_value) AS avg_bpm, min(value_value) AS min_bpm,
         max(value_value) AS max_bpm, count(*) AS sample_count
  FROM samples GROUP BY id, event_time::date, source_period, batch_id
), chosen AS (
  SELECT DISTINCT ON (id, event_key) * FROM daily
  ORDER BY id, event_key, source_period DESC, batch_id DESC
)
INSERT INTO raw.fitbit_heartrate_daily (user_id, hr_date, source_period, batch_id, avg_bpm, min_bpm, max_bpm, sample_count)
SELECT id, event_key, source_period, batch_id, avg_bpm, min_bpm, max_bpm, sample_count FROM chosen
ON CONFLICT (user_id, hr_date) DO UPDATE
SET source_period = EXCLUDED.source_period, batch_id = EXCLUDED.batch_id,
    avg_bpm = EXCLUDED.avg_bpm,
    min_bpm = EXCLUDED.min_bpm,
    max_bpm = EXCLUDED.max_bpm,
    sample_count = EXCLUDED.sample_count,
    loaded_at = now()
WHERE (EXCLUDED.source_period, EXCLUDED.batch_id) >=
      (raw.fitbit_heartrate_daily.source_period, raw.fitbit_heartrate_daily.batch_id);


DELETE FROM etl.etl_reconciliation WHERE batch_id = '${BATCH_ID}'::bigint AND source_name = 'fitbit/heartrate';
INSERT INTO etl.etl_reconciliation (batch_id, source_name, stage_count, raw_count, reject_count, status)
SELECT '${BATCH_ID}'::bigint, 'fitbit/heartrate',
       (SELECT count(*) FROM stage.fitbit_heartrate_raw WHERE batch_id = '${BATCH_ID}'::bigint),
       (SELECT count(*) FROM raw.fitbit_heartrate_daily WHERE batch_id = '${BATCH_ID}'::bigint),
       (SELECT count(*) FROM raw.fitbit_reject WHERE batch_id = '${BATCH_ID}'::bigint AND entity_name = 'heartrate'),
       'matched';


WITH parsed AS (
  SELECT s.*, etl.fitbit_timestamp(s.date) AS event_time,
         etl.source_number(s.weight_kg) AS weight_kg_value,
         etl.source_number(s.fat) AS fat_value,
         etl.source_number(s.bmi) AS bmi_value,
         CASE lower(trim(is_manual_report)) WHEN 'true' THEN true WHEN 'false' THEN false END AS manual_value
  FROM stage.fitbit_weight_log_raw AS s
  WHERE batch_id = '${BATCH_ID}'::bigint
), checked AS (
  SELECT *, (nullif(trim(id),'') IS NOT NULL AND event_time IS NOT NULL AND weight_kg_value BETWEEN .01 AND 9999.99 AND (nullif(trim(fat),'') IS NULL OR fat_value BETWEEN 0 AND 100) AND (nullif(trim(bmi),'') IS NULL OR bmi_value BETWEEN .01 AND 999.99) AND (nullif(trim(is_manual_report),'') IS NULL OR manual_value IS NOT NULL)) IS TRUE AS valid
  FROM parsed
), rejected AS (
  INSERT INTO raw.fitbit_reject (batch_id, entity_name, stage_id, reason_code, raw_payload)
  SELECT batch_id, 'weight_log', stage_id, 'INVALID_WEIGHT_LOG', to_jsonb(checked)
  FROM checked WHERE NOT valid
  ON CONFLICT (batch_id, entity_name, stage_id) DO NOTHING
),
chosen AS (
  SELECT DISTINCT ON (id, event_time AT TIME ZONE 'UTC') *, event_time AT TIME ZONE 'UTC' AS event_key
  FROM checked WHERE valid ORDER BY id, event_time AT TIME ZONE 'UTC', source_period DESC, stage_id DESC
)
INSERT INTO raw.fitbit_weight_log (user_id, logged_at, source_period, batch_id, weight_kg, fat_pct, bmi, is_manual_report, log_id)
SELECT id, event_key, source_period, batch_id, weight_kg_value, fat_value, bmi_value, manual_value, log_id FROM chosen
ON CONFLICT (user_id, logged_at) DO UPDATE
SET source_period = EXCLUDED.source_period, batch_id = EXCLUDED.batch_id,
    weight_kg = EXCLUDED.weight_kg,
    fat_pct = EXCLUDED.fat_pct,
    bmi = EXCLUDED.bmi,
    is_manual_report = EXCLUDED.is_manual_report,
    log_id = EXCLUDED.log_id,
    loaded_at = now()
WHERE (EXCLUDED.source_period, EXCLUDED.batch_id) >=
      (raw.fitbit_weight_log.source_period, raw.fitbit_weight_log.batch_id);


DELETE FROM etl.etl_reconciliation WHERE batch_id = '${BATCH_ID}'::bigint AND source_name = 'fitbit/weight_log';
INSERT INTO etl.etl_reconciliation (batch_id, source_name, stage_count, raw_count, reject_count, status)
SELECT '${BATCH_ID}'::bigint, 'fitbit/weight_log',
       (SELECT count(*) FROM stage.fitbit_weight_log_raw WHERE batch_id = '${BATCH_ID}'::bigint),
       (SELECT count(*) FROM raw.fitbit_weight_log WHERE batch_id = '${BATCH_ID}'::bigint),
       (SELECT count(*) FROM raw.fitbit_reject WHERE batch_id = '${BATCH_ID}'::bigint AND entity_name = 'weight_log'),
       'matched';


COMMIT;
