BEGIN;

CREATE OR REPLACE VIEW reporting.published_batch AS
SELECT batch_id, run_id, started_at, finished_at
FROM etl.etl_batch
WHERE status = 'succeeded' AND published
ORDER BY batch_id DESC LIMIT 1;

CREATE OR REPLACE VIEW reporting.workout AS
SELECT f.*, d.calendar_date AS workout_date, t.label AS workout_type, e.title AS exercise,
       s.age_band, s.gender, s.bmi_category
FROM reporting.published_batch b
JOIN dwh.fact_workout f USING (batch_id)
JOIN dwh.dim_date d USING (date_key)
JOIN dwh.dim_workout_type t USING (workout_type_key)
JOIN dwh.dim_exercise e USING (exercise_key)
JOIN dwh.dim_demographic_segment s USING (segment_key);

CREATE OR REPLACE VIEW reporting.fitbit_day AS
SELECT f.batch_id, f.user_id, f.date_key, d.calendar_date AS activity_date,
       f.source_period, f.source_batch_id, f.profile_key, f.segment_key, s.bmi_category, s.activity_band,
       f.total_steps, f.total_distance, f.calories,
       f.very_active_minutes, f.fairly_active_minutes, f.lightly_active_minutes, f.sedentary_minutes,
       l.total_minutes_asleep, l.total_time_in_bed, l.total_sleep_records,
       l.source_period AS sleep_source_period,
       h.avg_bpm, h.min_bpm, h.max_bpm, h.sample_count, h.source_period AS heart_rate_source_period
FROM reporting.published_batch b
JOIN dwh.fact_daily_activity f USING (batch_id)
LEFT JOIN dwh.fact_daily_sleep l USING (batch_id, user_id, date_key)
LEFT JOIN dwh.fact_daily_heart_rate h USING (batch_id, user_id, date_key)
JOIN dwh.dim_date d USING (date_key)
JOIN dwh.dim_demographic_segment s ON s.segment_key = f.segment_key;

CREATE OR REPLACE VIEW reporting.fitbit_sleep AS
SELECT f.*, d.calendar_date AS sleep_date, s.bmi_category
FROM reporting.published_batch b
JOIN dwh.fact_daily_sleep f USING (batch_id)
JOIN dwh.dim_date d USING (date_key)
JOIN dwh.dim_demographic_segment s USING (segment_key);

CREATE OR REPLACE VIEW reporting.fitbit_heart_rate AS
SELECT f.*, d.calendar_date AS hr_date, s.bmi_category
FROM reporting.published_batch b
JOIN dwh.fact_daily_heart_rate f USING (batch_id)
JOIN dwh.dim_date d USING (date_key)
JOIN dwh.dim_demographic_segment s USING (segment_key);

CREATE OR REPLACE VIEW reporting.fitbit_weight AS
SELECT f.*, d.calendar_date AS weight_date, s.bmi_category
FROM reporting.published_batch b
JOIN dwh.fact_weight_log f USING (batch_id)
JOIN dwh.dim_date d USING (date_key)
JOIN dwh.dim_demographic_segment s USING (segment_key);

CREATE OR REPLACE VIEW reporting.fitbit_profile AS
SELECT p.*, s.age_band, s.gender, s.bmi_category
FROM reporting.published_batch b
JOIN dwh.dim_user_profile_scd p USING (batch_id)
JOIN dwh.dim_demographic_segment s USING (segment_key);

CREATE OR REPLACE VIEW reporting.activity_profile AS
SELECT batch_id, date_key, activity_date, source_period, activity_band,
       count(*) AS user_days, sum(total_steps) AS total_steps, avg(total_steps) AS avg_daily_steps,
       sum(calories) AS total_calories, count(total_minutes_asleep) AS days_with_sleep,
       avg(total_minutes_asleep) AS avg_minutes_asleep, count(avg_bpm) AS days_with_heart_rate
FROM reporting.fitbit_day
GROUP BY batch_id, date_key, activity_date, source_period, activity_band;

CREATE OR REPLACE VIEW reporting.food_snapshot AS
SELECT f.*, d.calendar_date AS snapshot_date, food.fdc_id, food.description, food.category
FROM reporting.published_batch b
JOIN dwh.fact_food_snapshot f USING (batch_id)
JOIN dwh.dim_food food USING (food_key)
JOIN dwh.dim_date d USING (date_key);

CREATE OR REPLACE VIEW reporting.nutrient_profile AS
WITH category_coverage AS (
  SELECT batch_id, request_hash, date_key, category, count(DISTINCT food_key) AS foods
  FROM reporting.food_snapshot GROUP BY batch_id, request_hash, date_key, category
), nutrient_totals AS (
  SELECT batch_id, request_hash, date_key, category, nutrient_name, nutrient_unit,
         count(*) AS foods_with_nutrient_row, count(nutrient_amount) AS foods_with_amount,
         sum(nutrient_amount) AS total_amount, avg(nutrient_amount) AS avg_amount
  FROM reporting.food_snapshot
  WHERE nutrient_name IS NOT NULL
  GROUP BY batch_id, request_hash, date_key, category, nutrient_name, nutrient_unit
)
SELECT n.*, c.foods, foods_with_amount::numeric / c.foods AS amount_coverage
FROM nutrient_totals n JOIN category_coverage c USING (batch_id, request_hash, date_key, category);

COMMENT ON VIEW reporting.food_snapshot IS
  'USDA food composition only. No person, consumption, or causal relationship to Gym or Fitbit is observed.';
COMMENT ON VIEW reporting.nutrient_profile IS
  'Food composition by request/page, category, nutrient and unit. Denominator includes all foods in the group. NULL amounts are omitted from averages and totals. Reported zeros count. No consumption is observed.';
COMMENT ON VIEW reporting.activity_profile IS
  'Independent Fitbit activity by day, winning source period and activity band. Sleep coverage uses matched user/date observations; missing observations stay NULL. No food consumption or causal relationship is observed.';

CREATE OR REPLACE VIEW reporting.model_run AS
SELECT r.batch_id, r.model_run_id, m.model_key, m.algorithm, m.configuration, m.dataset_hash, m.seed, m.version
FROM reporting.published_batch b
JOIN dwh.model_run r USING (batch_id)
JOIN dwh.dim_model m USING (model_key);

CREATE OR REPLACE VIEW reporting.kpi AS
SELECT b.batch_id, b.finished_at,
       w.workouts AS gym_workouts, w.total_calories AS gym_total_calories,
       a.user_days AS fitbit_activity_days, a.users AS fitbit_active_users,
       a.total_steps AS fitbit_total_steps, a.total_calories AS fitbit_total_calories,
       s.sleep_days AS fitbit_sleep_days, s.avg_minutes_asleep AS fitbit_avg_minutes_asleep,
       f.foods AS usda_foods, f.reported_amounts AS usda_reported_nutrient_amounts,
       m.runs AS model_runs, q.warnings AS reconciliation_warnings, q.mismatches AS reconciliation_mismatches
FROM reporting.published_batch b
CROSS JOIN LATERAL (
  SELECT count(*) AS workouts, sum(calories_burned) AS total_calories FROM dwh.fact_workout WHERE batch_id = b.batch_id
) w
CROSS JOIN LATERAL (
  SELECT count(*) AS user_days, count(DISTINCT user_id) AS users,
         sum(total_steps) AS total_steps, sum(calories) AS total_calories
  FROM dwh.fact_daily_activity WHERE batch_id = b.batch_id
) a
CROSS JOIN LATERAL (
  SELECT count(*) AS sleep_days, avg(total_minutes_asleep) AS avg_minutes_asleep
  FROM dwh.fact_daily_sleep WHERE batch_id = b.batch_id
) s
CROSS JOIN LATERAL (
  SELECT count(DISTINCT fdc_id) AS foods, count(nutrient_amount) AS reported_amounts
  FROM dwh.fact_food_snapshot JOIN dwh.dim_food USING (food_key) WHERE batch_id = b.batch_id
) f
CROSS JOIN LATERAL (SELECT count(*) AS runs FROM dwh.model_run WHERE batch_id = b.batch_id) m
CROSS JOIN LATERAL (
  SELECT count(*) FILTER (WHERE status = 'warning') AS warnings,
         count(*) FILTER (WHERE status = 'mismatch') AS mismatches
  FROM etl.etl_reconciliation WHERE batch_id = b.batch_id
) q;

-- Business views are publication-scoped. Operations also needs failed and running attempts.
CREATE OR REPLACE VIEW reporting.etl_run AS
SELECT e.batch_id, e.run_id, e.started_at, e.finished_at, e.finished_at - e.started_at AS duration,
       e.status, coalesce(e.batch_id = b.batch_id, false) AS is_current_publication
FROM etl.etl_batch e LEFT JOIN reporting.published_batch b USING (batch_id);

CREATE OR REPLACE VIEW reporting.etl_reconciliation AS
SELECT batch_id, source_name, source_count, stage_count, raw_count, dwh_count, reject_count, represented_count,
       excluded_count, exclusion_reason, unaccounted_count, snapshot_raw_count, snapshot_dwh_count, status, checked_at
FROM etl.etl_reconciliation;

CREATE OR REPLACE VIEW reporting.etl_log AS
SELECT batch_id, job_name, transformation_name, level, message, logged_at, details_json
FROM etl.etl_log;

CREATE OR REPLACE VIEW reporting.etl_watermark AS
SELECT source_name, watermark_key, watermark_value, updated_at, batch_id FROM etl.etl_watermark;

CREATE OR REPLACE VIEW reporting.etl_api_audit AS
SELECT batch_id, source_name, request_hash, http_status, page_number, fetched_at FROM etl.api_audit;

CREATE INDEX IF NOT EXISTS etl_batch_latest_publication_idx
  ON etl.etl_batch (batch_id DESC) WHERE status = 'succeeded' AND published;

ALTER DEFAULT PRIVILEGES IN SCHEMA reporting REVOKE SELECT ON TABLES FROM fitpulse_reporting;
REVOKE ALL ON SCHEMA raw, stage, dwh, etl FROM fitpulse_reporting;
REVOKE CREATE ON SCHEMA reporting FROM fitpulse_reporting;
REVOKE ALL ON ALL TABLES IN SCHEMA reporting FROM fitpulse_reporting;
GRANT SELECT ON reporting.published_batch, reporting.kpi, reporting.workout,
  reporting.fitbit_day, reporting.fitbit_sleep, reporting.fitbit_heart_rate, reporting.fitbit_weight,
  reporting.fitbit_profile, reporting.activity_profile, reporting.food_snapshot, reporting.nutrient_profile,
  reporting.model_run, reporting.etl_run, reporting.etl_reconciliation,
  reporting.etl_log, reporting.etl_watermark, reporting.etl_api_audit TO fitpulse_reporting;

COMMIT;
