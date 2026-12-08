CREATE FUNCTION pg_temp.require_ml(condition boolean, failure text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF condition IS DISTINCT FROM true THEN RAISE EXCEPTION 'J11: %', failure; END IF;
END;
$$;

SELECT pg_temp.require_ml((SELECT count(*) = 1 FROM ml_stage_run), 'run.tsv must contain exactly one run');
SELECT pg_advisory_xact_lock(hashtextextended(model_run_id, 11)) FROM ml_stage_run;
SELECT pg_temp.require_ml(
  b.status = 'succeeded' AND b.published AND r.source_sha256 = :'source_hash'
  AND r.model_run_id = encode(sha256(convert_to(r.source_sha256 || r.code_sha256 || r.weka_version, 'UTF8')), 'hex')
  AND r.weka_version = '3.8.6',
  'run must identify its source export and a successfully published batch')
FROM ml_stage_run r LEFT JOIN etl.etl_batch b USING (batch_id);
SELECT pg_temp.require_ml(
  r.model_count = (SELECT count(*) FROM ml_stage_models)
  AND r.prediction_count = (SELECT count(*) FROM ml_stage_predictions)
  AND r.metric_count = (SELECT count(*) FROM ml_stage_metrics)
  AND r.anomaly_count = (SELECT count(*) FROM ml_stage_anomalies), 'file row counts differ from run.tsv')
FROM ml_stage_run r;
SELECT pg_temp.require_ml(NOT EXISTS (
  SELECT FROM ml_stage_run s JOIN dwh.ml_run r USING (model_run_id)
  WHERE r.artifact_sha256 <> :'artifact_hash'
), 'different artifacts already loaded for this run');

SELECT pg_temp.require_ml(NOT EXISTS (
  SELECT task FROM ml_stage_models WHERE task <> 'anomaly'
  GROUP BY task HAVING count(*) FILTER (WHERE selected) <> 1
), 'expected one selected model per supervised task');

SELECT pg_temp.require_ml(NOT EXISTS (
  SELECT FROM ml_stage_predictions p CROSS JOIN ml_stage_run r
  LEFT JOIN dwh.fact_workout w ON w.batch_id = r.batch_id AND
    w.workout_source_key = convert_from(decode(p.source_key,'hex'),'UTF8')
  WHERE w.workout_source_key IS NULL OR NOT coalesce(CASE p.task
    WHEN 'regression' THEN p.actual::double precision = w.calories_burned::double precision
      AND p.predicted::double precision > '-Infinity' AND p.predicted::double precision < 'Infinity'
      AND p.residual = p.actual::double precision - p.predicted::double precision
    WHEN 'classification' THEN p.actual = w.experience_level
      AND p.actual IN ('Beginner','Intermediate','Advanced')
      AND p.predicted IN ('Beginner','Intermediate','Advanced') AND p.residual IS NULL
    ELSE false END, false)
), 'prediction key, target or residual failed validation');

SELECT pg_temp.require_ml(NOT EXISTS (
  SELECT FROM ml_stage_anomalies
  WHERE population IS NULL OR source_key IS NULL OR population NOT IN ('workout','heart_rate')
     OR (population = 'workout') <> (date_key IS NULL)
), 'invalid anomaly source grain');

SELECT pg_temp.require_ml(NOT EXISTS (
  SELECT FROM (
    SELECT task, model_version, partition, count(*) AS n
    FROM ml_stage_predictions GROUP BY task, model_version, partition
  ) predictions
  FULL JOIN (SELECT * FROM ml_stage_metrics WHERE metric = 'n') metrics USING (task, model_version, partition)
  WHERE predictions.n IS DISTINCT FROM metrics.value
), 'prediction totals do not reconcile with evaluation metrics');

WITH inserted AS (
  INSERT INTO dwh.ml_run
  SELECT r.*, :'artifact_hash' FROM ml_stage_run r ON CONFLICT DO NOTHING
  RETURNING model_run_id
)
SELECT EXISTS (SELECT FROM inserted) AS new_run \gset

\if :new_run
INSERT INTO dwh.model_run (batch_id, model_run_id, model_key, evaluation_run_id, selected)
SELECT r.batch_id, r.model_run_id || '/' || m.task || '/' || m.model_version,
       dwh.register_model(m.algorithm,
         jsonb_build_object('task', m.task, 'options', coalesce(m.options, ''), 'weka_version', r.weka_version,
                            'code_sha256', r.code_sha256, 'folds', r.folds),
         CASE m.task WHEN 'regression' THEN :'regression_hash' WHEN 'classification' THEN :'classification_hash'
                     ELSE r.source_sha256 END,
         r.seed, m.model_version),
       r.model_run_id, m.selected
FROM ml_stage_models m CROSS JOIN ml_stage_run r
ORDER BY m.task, m.model_version;

INSERT INTO dwh.ml_prediction
SELECT r.batch_id, r.model_run_id || '/' || p.task || '/' || p.model_version, p.partition,
       convert_from(decode(p.source_key,'hex'),'UTF8'), p.actual, p.predicted, p.residual
FROM ml_stage_predictions p CROSS JOIN ml_stage_run r;

INSERT INTO dwh.ml_metric
SELECT r.batch_id, r.model_run_id || '/' || m.task || '/' || m.model_version,
       m.partition, m.metric, m.actual_class, m.predicted_class, m.value
FROM ml_stage_metrics m CROSS JOIN ml_stage_run r
WHERE m.task <> 'anomaly';

INSERT INTO dwh.ml_anomaly
SELECT r.batch_id, r.model_run_id || '/anomaly/' || a.model_version,
       CASE WHEN a.population = 'workout' THEN convert_from(decode(a.source_key,'hex'),'UTF8') END,
       CASE WHEN a.population = 'heart_rate' THEN convert_from(decode(a.source_key,'hex'),'UTF8') END,
       a.date_key, a.reason, a.observed, a.lower_bound, a.upper_bound
FROM ml_stage_anomalies a CROSS JOIN ml_stage_run r;

INSERT INTO etl.etl_log (batch_id, job_name, level, message, details_json)
SELECT batch_id, 'J11', 'INFO', 'ML artifacts loaded',
       jsonb_build_object('model_run_id', model_run_id, 'models', model_count, 'predictions', prediction_count,
                          'metrics', metric_count, 'anomalies', anomaly_count) FROM ml_stage_run;
\endif

WITH registered AS (
  SELECT d.batch_id, d.model_run_id
  FROM dwh.model_run d JOIN ml_stage_run r ON (d.batch_id, d.evaluation_run_id) = (r.batch_id, r.model_run_id)
)
SELECT pg_temp.require_ml(
  r.model_count = (SELECT count(*) FROM registered)
  AND r.prediction_count = (SELECT count(*) FROM dwh.ml_prediction p JOIN registered d
                            ON (p.batch_id, p.registered_run_id) = (d.batch_id, d.model_run_id))
  AND r.metric_count = (SELECT count(*) FROM dwh.ml_metric m JOIN registered d
                        ON (m.batch_id, m.registered_run_id) = (d.batch_id, d.model_run_id))
  AND r.anomaly_count = (SELECT count(*) FROM dwh.ml_anomaly a JOIN registered d
                         ON (a.batch_id, a.registered_run_id) = (d.batch_id, d.model_run_id)),
  'warehouse row counts differ from run.tsv')
FROM ml_stage_run r;

SELECT model_run_id, model_count, prediction_count, metric_count, anomaly_count FROM ml_stage_run;
COMMIT;
