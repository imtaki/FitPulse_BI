BEGIN;

CREATE TEMP TABLE ml_stage_run ON COMMIT DROP AS
SELECT model_run_id, batch_id, weka_version, seed, folds, source_sha256, code_sha256,
       model_count, prediction_count, metric_count, anomaly_count FROM dwh.ml_run WITH NO DATA;
CREATE TEMP TABLE ml_stage_models (
  task text NOT NULL CHECK (task IN ('regression','classification','anomaly')),
  model_version text NOT NULL CHECK (model_version ~ '^[a-z0-9-]+$'),
  algorithm text NOT NULL CHECK (btrim(algorithm) <> ''),
  options text,
  selected boolean NOT NULL CHECK (task <> 'anomaly' OR NOT selected),
  PRIMARY KEY (task, model_version)
) ON COMMIT DROP;
CREATE TEMP TABLE ml_stage_predictions ON COMMIT DROP AS
SELECT ''::text AS task, ''::text AS model_version, partition, workout_source_key AS source_key, actual, predicted, residual
FROM dwh.ml_prediction WITH NO DATA;
CREATE TEMP TABLE ml_stage_metrics ON COMMIT DROP AS
SELECT ''::text AS task, ''::text AS model_version, partition, metric, actual_class, predicted_class, value
FROM dwh.ml_metric WITH NO DATA;
CREATE TEMP TABLE ml_stage_anomalies ON COMMIT DROP AS
SELECT ''::text AS model_version, ''::text AS population, ''::text AS source_key, date_key, reason, observed,
       lower_bound, upper_bound
FROM dwh.ml_anomaly WITH NO DATA;
