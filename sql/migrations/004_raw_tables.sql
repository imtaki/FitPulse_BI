-- FP-025..FP-028: Typed, deduplicated raw tables and reject quarantine tables

CREATE TABLE IF NOT EXISTS raw.gym_workout (
  natural_key              TEXT PRIMARY KEY,
  batch_id                 BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id),
  age                      INTEGER CHECK (age BETWEEN 10 AND 120),
  age_band                 TEXT NOT NULL,
  gender                   TEXT NOT NULL,
  weight_kg                NUMERIC(6,2) CHECK (weight_kg > 0),
  height_m                 NUMERIC(4,2) CHECK (height_m > 0),
  bmi                      NUMERIC(5,2) CHECK (bmi > 0),
  bmi_category             TEXT NOT NULL,
  max_bpm                  INTEGER CHECK (max_bpm BETWEEN 30 AND 230),
  avg_bpm                  INTEGER CHECK (avg_bpm BETWEEN 30 AND 220),
  resting_bpm              INTEGER CHECK (resting_bpm BETWEEN 25 AND 150),
  duration_minutes         NUMERIC(6,2) CHECK (duration_minutes > 0),
  calories_burned          NUMERIC(8,2) CHECK (calories_burned >= 0),
  workout_type             TEXT NOT NULL,
  experience_level         TEXT NOT NULL,
  is_statistical_outlier   BOOLEAN NOT NULL DEFAULT FALSE,
  source_file              TEXT NOT NULL,
  loaded_at                TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS raw.gym_workout_reject (
  reject_id      BIGSERIAL PRIMARY KEY,
  batch_id       BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id),
  stage_id       BIGINT NOT NULL,
  reason_code    TEXT NOT NULL,
  raw_payload    JSONB NOT NULL,
  rejected_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (batch_id, stage_id)
);

CREATE TABLE IF NOT EXISTS raw.fitbit_daily_activity (
  user_id                  TEXT NOT NULL,
  activity_date            DATE NOT NULL,
  source_period            TEXT NOT NULL,
  batch_id                 BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id),
  total_steps              INTEGER NOT NULL CHECK (total_steps >= 0),
  total_distance           NUMERIC(8,3) NOT NULL CHECK (total_distance >= 0),
  very_active_minutes      INTEGER NOT NULL CHECK (very_active_minutes >= 0),
  fairly_active_minutes    INTEGER NOT NULL CHECK (fairly_active_minutes >= 0),
  lightly_active_minutes   INTEGER NOT NULL CHECK (lightly_active_minutes >= 0),
  sedentary_minutes        INTEGER NOT NULL CHECK (sedentary_minutes >= 0),
  calories                 INTEGER NOT NULL CHECK (calories >= 0),
  loaded_at                TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, activity_date)
);

CREATE TABLE IF NOT EXISTS raw.fitbit_sleep_day (
  user_id               TEXT NOT NULL,
  sleep_date            DATE NOT NULL,
  source_period         TEXT NOT NULL,
  batch_id              BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id),
  total_sleep_records   INTEGER NOT NULL CHECK (total_sleep_records >= 0),
  total_minutes_asleep  INTEGER NOT NULL CHECK (total_minutes_asleep >= 0),
  total_time_in_bed     INTEGER NOT NULL CHECK (total_time_in_bed >= total_minutes_asleep),
  loaded_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, sleep_date)
);

CREATE TABLE IF NOT EXISTS raw.fitbit_heartrate_daily (
  user_id        TEXT NOT NULL,
  hr_date        DATE NOT NULL,
  source_period  TEXT NOT NULL,
  batch_id       BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id),
  avg_bpm        NUMERIC(6,2) NOT NULL CHECK (avg_bpm BETWEEN 30 AND 220),
  min_bpm        INTEGER NOT NULL CHECK (min_bpm BETWEEN 30 AND 220),
  max_bpm        INTEGER NOT NULL CHECK (max_bpm BETWEEN 30 AND 220),
  sample_count   INTEGER NOT NULL CHECK (sample_count > 0),
  loaded_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, hr_date)
);

CREATE TABLE IF NOT EXISTS raw.fitbit_weight_log (
  user_id           TEXT NOT NULL,
  logged_at         TIMESTAMPTZ NOT NULL,
  source_period     TEXT NOT NULL,
  batch_id          BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id),
  weight_kg         NUMERIC(6,2) NOT NULL CHECK (weight_kg > 0),
  fat_pct           NUMERIC(5,2),
  bmi               NUMERIC(5,2) CHECK (bmi > 0),
  is_manual_report  BOOLEAN,
  log_id            TEXT,
  loaded_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, logged_at)
);

CREATE TABLE IF NOT EXISTS raw.fitbit_reject (
  reject_id      BIGSERIAL PRIMARY KEY,
  batch_id       BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id),
  entity_name    TEXT NOT NULL,
  stage_id       BIGINT NOT NULL,
  reason_code    TEXT NOT NULL,
  raw_payload    JSONB NOT NULL,
  rejected_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (batch_id, entity_name, stage_id)
);

CREATE TABLE IF NOT EXISTS raw.exercise_catalog (
  exercise_key    TEXT PRIMARY KEY,
  batch_id        BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id),
  title_canonical TEXT NOT NULL,
  title_raw       TEXT NOT NULL,
  source_row_id   TEXT NOT NULL,
  exercise_type   TEXT NOT NULL,
  body_part       TEXT NOT NULL,
  equipment       TEXT NOT NULL,
  difficulty      TEXT NOT NULL,
  rating          NUMERIC(4,2),
  loaded_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS raw.food_nutrition (
  fdc_id            BIGINT NOT NULL,
  nutrient_name     TEXT NOT NULL,
  request_hash      TEXT NOT NULL,
  mongo_doc_id      TEXT NOT NULL,
  food_item_hash    TEXT NOT NULL,
  batch_id          BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id),
  food_description  TEXT NOT NULL,
  food_category     TEXT NOT NULL,
  nutrient_unit     TEXT,
  nutrient_amount   NUMERIC(12,4),
  loaded_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (fdc_id, nutrient_name, request_hash)
);
