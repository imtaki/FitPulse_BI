BEGIN;

CREATE TABLE IF NOT EXISTS dwh.ml_run (
  model_run_id text PRIMARY KEY CHECK (model_run_id ~ '^[0-9a-f]{64}$'),
  batch_id bigint NOT NULL REFERENCES etl.etl_batch,
  weka_version text NOT NULL,
  seed integer NOT NULL,
  folds integer NOT NULL CHECK (folds > 1),
  source_sha256 text NOT NULL CHECK (source_sha256 ~ '^[0-9a-f]{64}$'),
  code_sha256 text NOT NULL CHECK (code_sha256 ~ '^[0-9a-f]{64}$'),
  model_count integer NOT NULL CHECK (model_count >= 0),
  prediction_count integer NOT NULL CHECK (prediction_count >= 0),
  metric_count integer NOT NULL CHECK (metric_count >= 0),
  anomaly_count integer NOT NULL CHECK (anomaly_count >= 0),
  artifact_sha256 text NOT NULL CHECK (artifact_sha256 ~ '^[0-9a-f]{64}$')
);

ALTER TABLE dwh.model_run
  ADD COLUMN IF NOT EXISTS evaluation_run_id text REFERENCES dwh.ml_run (model_run_id),
  ADD COLUMN IF NOT EXISTS selected boolean NOT NULL DEFAULT false;
CREATE INDEX IF NOT EXISTS model_run_evaluation_idx ON dwh.model_run (evaluation_run_id);

CREATE TABLE IF NOT EXISTS dwh.ml_prediction (
  batch_id bigint NOT NULL,
  registered_run_id text NOT NULL,
  partition text NOT NULL CHECK (partition IN ('train_cv','test')),
  workout_source_key text NOT NULL,
  actual text NOT NULL,
  predicted text NOT NULL,
  residual double precision,
  PRIMARY KEY (batch_id, registered_run_id, partition, workout_source_key),
  FOREIGN KEY (batch_id, registered_run_id) REFERENCES dwh.model_run,
  FOREIGN KEY (batch_id, workout_source_key) REFERENCES dwh.fact_workout
);

CREATE TABLE IF NOT EXISTS dwh.ml_metric (
  batch_id bigint NOT NULL,
  registered_run_id text NOT NULL,
  partition text NOT NULL CHECK (partition IN ('train_cv','test')),
  metric text NOT NULL,
  actual_class text,
  predicted_class text,
  value double precision NOT NULL CHECK (value > '-Infinity' AND value < 'Infinity'),
  UNIQUE NULLS NOT DISTINCT (batch_id, registered_run_id, partition, metric, actual_class, predicted_class),
  FOREIGN KEY (batch_id, registered_run_id) REFERENCES dwh.model_run
);

CREATE TABLE IF NOT EXISTS dwh.ml_anomaly (
  batch_id bigint NOT NULL,
  registered_run_id text NOT NULL,
  workout_source_key text,
  user_id text,
  date_key integer,
  reason text NOT NULL CHECK (btrim(reason) <> ''),
  observed double precision NOT NULL CHECK (observed > '-Infinity' AND observed < 'Infinity'),
  lower_bound double precision CHECK (lower_bound > '-Infinity' AND lower_bound < 'Infinity'),
  upper_bound double precision CHECK (upper_bound > '-Infinity' AND upper_bound < 'Infinity'),
  CHECK ((workout_source_key IS NOT NULL AND user_id IS NULL AND date_key IS NULL)
      OR (workout_source_key IS NULL AND user_id IS NOT NULL AND date_key IS NOT NULL)),
  UNIQUE NULLS NOT DISTINCT (batch_id, registered_run_id, workout_source_key, user_id, date_key, reason),
  FOREIGN KEY (batch_id, registered_run_id) REFERENCES dwh.model_run,
  FOREIGN KEY (batch_id, workout_source_key) REFERENCES dwh.fact_workout,
  FOREIGN KEY (batch_id, user_id, date_key) REFERENCES dwh.fact_daily_heart_rate
);

CREATE OR REPLACE VIEW reporting.ml_run AS
SELECT r.* FROM dwh.ml_run r JOIN etl.etl_batch b USING (batch_id)
WHERE b.status = 'succeeded' AND b.published;

CREATE OR REPLACE VIEW reporting.ml_prediction AS
SELECT r.model_run_id, m.configuration->>'task' AS task, m.version AS model_version, p.*, m.algorithm, d.selected
FROM reporting.ml_run r JOIN dwh.model_run d ON (d.batch_id, d.evaluation_run_id) = (r.batch_id, r.model_run_id)
JOIN dwh.ml_prediction p ON (p.batch_id, p.registered_run_id) = (d.batch_id, d.model_run_id)
JOIN dwh.dim_model m USING (model_key);

CREATE OR REPLACE VIEW reporting.ml_metric AS
SELECT r.model_run_id, m.configuration->>'task' AS task, m.version AS model_version, v.*, m.algorithm, d.selected
FROM reporting.ml_run r JOIN dwh.model_run d ON (d.batch_id, d.evaluation_run_id) = (r.batch_id, r.model_run_id)
JOIN dwh.ml_metric v ON (v.batch_id, v.registered_run_id) = (d.batch_id, d.model_run_id)
JOIN dwh.dim_model m USING (model_key);

CREATE OR REPLACE VIEW reporting.ml_anomaly AS
SELECT r.model_run_id, m.version AS model_version, a.*, m.algorithm, 'screening'::text AS partition,
       CASE WHEN a.workout_source_key IS NOT NULL THEN 'workout' ELSE 'heart_rate' END AS population,
       coalesce(w.source_batch_id, h.source_batch_id) AS source_batch_id,
       w.source_file, h.source_period
FROM reporting.ml_run r JOIN dwh.model_run d ON (d.batch_id, d.evaluation_run_id) = (r.batch_id, r.model_run_id)
JOIN dwh.ml_anomaly a ON (a.batch_id, a.registered_run_id) = (d.batch_id, d.model_run_id)
JOIN dwh.dim_model m USING (model_key)
LEFT JOIN dwh.fact_workout w ON (a.batch_id, a.workout_source_key) = (w.batch_id, w.workout_source_key)
LEFT JOIN dwh.fact_daily_heart_rate h ON (a.batch_id, a.user_id, a.date_key) = (h.batch_id, h.user_id, h.date_key);

GRANT SELECT ON reporting.ml_run, reporting.ml_prediction, reporting.ml_metric, reporting.ml_anomaly
TO fitpulse_reporting, fitpulse_etl;

COMMIT;
