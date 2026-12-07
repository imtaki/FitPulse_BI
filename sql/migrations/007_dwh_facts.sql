BEGIN;

ALTER TABLE raw.food_nutrition DROP CONSTRAINT IF EXISTS food_nutrition_pkey;
CREATE UNIQUE INDEX IF NOT EXISTS food_nutrition_snapshot_grain
  ON raw.food_nutrition (batch_id, request_hash, fdc_id, nutrient_name, nutrient_unit) NULLS NOT DISTINCT;

CREATE TABLE IF NOT EXISTS raw.food_snapshot_item (
  batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  request_hash text NOT NULL,
  fdc_id bigint NOT NULL,
  mongo_doc_id text NOT NULL,
  food_description text NOT NULL,
  food_category text NOT NULL,
  fetched_at timestamptz NOT NULL,
  PRIMARY KEY (batch_id, request_hash, fdc_id)
);
INSERT INTO raw.food_snapshot_item
SELECT DISTINCT ON (n.batch_id, n.request_hash, n.fdc_id)
       n.batch_id, n.request_hash, n.fdc_id, n.mongo_doc_id,
       n.food_description, n.food_category, coalesce(p.fetched_at, n.loaded_at)
FROM raw.food_nutrition n
LEFT JOIN etl.food_response_documents p USING (mongo_doc_id)
ORDER BY n.batch_id, n.request_hash, n.fdc_id, n.nutrient_name, n.nutrient_unit
ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS dwh.fact_workout (
  batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  workout_source_key text NOT NULL REFERENCES raw.gym_workout,
  source_batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  source_file text NOT NULL,
  date_key integer NOT NULL REFERENCES dwh.dim_date,
  segment_key bigint NOT NULL REFERENCES dwh.dim_demographic_segment,
  workout_type_key bigint NOT NULL REFERENCES dwh.dim_workout_type,
  exercise_key bigint NOT NULL REFERENCES dwh.dim_exercise,
  experience_level text NOT NULL,
  age integer,
  weight_kg numeric(6,2),
  height_m numeric(4,2),
  bmi numeric(5,2),
  max_bpm integer,
  avg_bpm integer,
  resting_bpm integer,
  duration_minutes numeric(6,2),
  calories_burned numeric(8,2),
  is_statistical_outlier boolean NOT NULL,
  PRIMARY KEY (batch_id, workout_source_key)
);
CREATE INDEX IF NOT EXISTS fact_workout_type_segment_idx
  ON dwh.fact_workout (batch_id, workout_type_key, segment_key);

CREATE TABLE IF NOT EXISTS dwh.fact_daily_activity (
  batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  user_id text NOT NULL CHECK (btrim(user_id) <> ''),
  date_key integer NOT NULL REFERENCES dwh.dim_date CHECK (date_key <> 0),
  source_period text NOT NULL,
  source_batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  profile_key bigint NOT NULL REFERENCES dwh.user_profile_version,
  segment_key bigint NOT NULL REFERENCES dwh.dim_demographic_segment,
  total_steps integer NOT NULL,
  total_distance numeric(8,3) NOT NULL,
  very_active_minutes integer NOT NULL,
  fairly_active_minutes integer NOT NULL,
  lightly_active_minutes integer NOT NULL,
  sedentary_minutes integer NOT NULL,
  calories integer NOT NULL,
  PRIMARY KEY (batch_id, user_id, date_key)
);
CREATE INDEX IF NOT EXISTS fact_activity_date_idx ON dwh.fact_daily_activity (batch_id, date_key);

CREATE TABLE IF NOT EXISTS dwh.fact_daily_sleep (
  batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  user_id text NOT NULL CHECK (btrim(user_id) <> ''),
  date_key integer NOT NULL REFERENCES dwh.dim_date CHECK (date_key <> 0),
  source_period text NOT NULL,
  source_batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  profile_key bigint NOT NULL REFERENCES dwh.user_profile_version,
  segment_key bigint NOT NULL REFERENCES dwh.dim_demographic_segment,
  total_sleep_records integer NOT NULL,
  total_minutes_asleep integer NOT NULL,
  total_time_in_bed integer NOT NULL,
  PRIMARY KEY (batch_id, user_id, date_key)
);
CREATE INDEX IF NOT EXISTS fact_sleep_date_idx ON dwh.fact_daily_sleep (batch_id, date_key);

CREATE TABLE IF NOT EXISTS dwh.fact_daily_heart_rate (
  batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  user_id text NOT NULL CHECK (btrim(user_id) <> ''),
  date_key integer NOT NULL REFERENCES dwh.dim_date CHECK (date_key <> 0),
  source_period text NOT NULL,
  source_batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  profile_key bigint NOT NULL REFERENCES dwh.user_profile_version,
  segment_key bigint NOT NULL REFERENCES dwh.dim_demographic_segment,
  avg_bpm numeric(6,2) NOT NULL,
  min_bpm integer NOT NULL,
  max_bpm integer NOT NULL,
  sample_count integer NOT NULL,
  PRIMARY KEY (batch_id, user_id, date_key)
);
CREATE INDEX IF NOT EXISTS fact_heart_rate_date_idx ON dwh.fact_daily_heart_rate (batch_id, date_key);

CREATE TABLE IF NOT EXISTS dwh.fact_weight_log (
  batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  user_id text NOT NULL CHECK (btrim(user_id) <> ''),
  logged_at timestamptz NOT NULL,
  date_key integer NOT NULL REFERENCES dwh.dim_date CHECK (date_key <> 0),
  source_period text NOT NULL,
  source_batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  profile_key bigint NOT NULL REFERENCES dwh.user_profile_version,
  segment_key bigint NOT NULL REFERENCES dwh.dim_demographic_segment,
  weight_kg numeric(6,2) NOT NULL,
  fat_pct numeric(5,2),
  bmi numeric(5,2),
  is_manual_report boolean,
  log_id text,
  PRIMARY KEY (batch_id, user_id, logged_at)
);
CREATE INDEX IF NOT EXISTS fact_weight_date_idx ON dwh.fact_weight_log (batch_id, date_key);

CREATE TABLE IF NOT EXISTS dwh.fact_food_snapshot (
  batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  request_hash text NOT NULL,
  food_key bigint NOT NULL REFERENCES dwh.dim_food,
  date_key integer NOT NULL REFERENCES dwh.dim_date CHECK (date_key <> 0),
  fetched_at timestamptz NOT NULL,
  mongo_doc_id text NOT NULL,
  food_item_hash text,
  nutrient_name text,
  nutrient_unit text,
  nutrient_amount numeric(12,4),
  UNIQUE NULLS NOT DISTINCT (batch_id, request_hash, food_key, nutrient_name, nutrient_unit)
);
CREATE INDEX IF NOT EXISTS fact_food_date_idx ON dwh.fact_food_snapshot (batch_id, date_key);

ALTER TABLE etl.etl_reconciliation
  ADD COLUMN IF NOT EXISTS source_count bigint,
  ADD COLUMN IF NOT EXISTS represented_count bigint,
  ADD COLUMN IF NOT EXISTS excluded_count bigint,
  ADD COLUMN IF NOT EXISTS exclusion_reason text,
  ADD COLUMN IF NOT EXISTS unaccounted_count bigint,
  ADD COLUMN IF NOT EXISTS snapshot_raw_count bigint,
  ADD COLUMN IF NOT EXISTS snapshot_dwh_count bigint;

COMMIT;
