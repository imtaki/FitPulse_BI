-- FP-021, FP-022, FP-023: source-shaped landing tables with complete file/run lineage

CREATE TABLE IF NOT EXISTS stage.gym_workout_raw (
  stage_id BIGSERIAL PRIMARY KEY,
  batch_id BIGINT NOT NULL REFERENCES etl.etl_batch(batch_id) ON DELETE CASCADE,
  run_id TEXT NOT NULL,
  source_file TEXT NOT NULL,
  content_hash TEXT NOT NULL,
  ingested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  age TEXT, gender TEXT, weight_kg TEXT, height_m TEXT, max_bpm TEXT,
  avg_bpm TEXT, resting_bpm TEXT, session_duration_hours TEXT,
  calories_burned TEXT, workout_type TEXT, fat_percentage TEXT,
  water_intake_liters TEXT, workout_frequency_days TEXT,
  experience_level TEXT, bmi TEXT
);

CREATE TABLE IF NOT EXISTS stage.fitbit_daily_activity_raw (
  stage_id BIGSERIAL PRIMARY KEY,
  batch_id BIGINT NOT NULL REFERENCES etl.etl_batch(batch_id) ON DELETE CASCADE,
  run_id TEXT NOT NULL, source_period TEXT NOT NULL,
  source_file TEXT NOT NULL, content_hash TEXT NOT NULL,
  ingested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  id TEXT, activity_date TEXT, total_steps TEXT, total_distance TEXT,
  tracker_distance TEXT, logged_activities_distance TEXT,
  very_active_distance TEXT, moderately_active_distance TEXT,
  light_active_distance TEXT, sedentary_active_distance TEXT,
  very_active_minutes TEXT, fairly_active_minutes TEXT,
  lightly_active_minutes TEXT, sedentary_minutes TEXT, calories TEXT
);

CREATE TABLE IF NOT EXISTS stage.fitbit_sleep_day_raw (
  stage_id BIGSERIAL PRIMARY KEY,
  batch_id BIGINT NOT NULL REFERENCES etl.etl_batch(batch_id) ON DELETE CASCADE,
  run_id TEXT NOT NULL, source_period TEXT NOT NULL,
  source_file TEXT NOT NULL, content_hash TEXT NOT NULL,
  ingested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  id TEXT, sleep_day TEXT, total_sleep_records TEXT,
  total_minutes_asleep TEXT, total_time_in_bed TEXT
);

CREATE TABLE IF NOT EXISTS stage.fitbit_heartrate_raw (
  stage_id BIGSERIAL PRIMARY KEY,
  batch_id BIGINT NOT NULL REFERENCES etl.etl_batch(batch_id) ON DELETE CASCADE,
  run_id TEXT NOT NULL, source_period TEXT NOT NULL,
  source_file TEXT NOT NULL, content_hash TEXT NOT NULL,
  ingested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  id TEXT, time TEXT, value TEXT
);

CREATE TABLE IF NOT EXISTS stage.fitbit_weight_log_raw (
  stage_id BIGSERIAL PRIMARY KEY,
  batch_id BIGINT NOT NULL REFERENCES etl.etl_batch(batch_id) ON DELETE CASCADE,
  run_id TEXT NOT NULL, source_period TEXT NOT NULL,
  source_file TEXT NOT NULL, content_hash TEXT NOT NULL,
  ingested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  id TEXT, date TEXT, weight_kg TEXT, weight_pounds TEXT,
  fat TEXT, bmi TEXT, is_manual_report TEXT, log_id TEXT
);

CREATE TABLE IF NOT EXISTS stage.exercise_catalog_raw (
  stage_id BIGSERIAL PRIMARY KEY,
  batch_id BIGINT NOT NULL REFERENCES etl.etl_batch(batch_id) ON DELETE CASCADE,
  run_id TEXT NOT NULL, source_file TEXT NOT NULL, content_hash TEXT NOT NULL,
  ingested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  source_row_id TEXT, title TEXT, description TEXT, type TEXT,
  body_part TEXT, equipment TEXT, level TEXT, rating TEXT, rating_desc TEXT
);
