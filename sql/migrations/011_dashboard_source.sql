BEGIN;

CREATE OR REPLACE VIEW reporting.ml_run_status AS
SELECT r.model_run_id, r.batch_id, r.prediction_count, load.loaded_at
FROM reporting.ml_run r
LEFT JOIN LATERAL (
  SELECT min(logged_at) AS loaded_at FROM etl.etl_log
  WHERE batch_id = r.batch_id AND job_name = 'J11' AND level = 'INFO'
    AND details_json->>'model_run_id' = r.model_run_id
) load ON true;

CREATE OR REPLACE VIEW reporting.ml_source_observation AS
SELECT r.model_run_id, r.batch_id, 'workout/' || w.workout_source_key AS observation,
       'Gym'::text AS population, w.source_batch_id, w.source_file AS source,
       w.workout_source_key AS source_key, d.calendar_date AS observation_date,
       w.calories_burned, w.experience_level, w.duration_minutes, w.avg_bpm, w.max_bpm,
       NULL::integer AS min_bpm, NULL::integer AS sample_count
FROM reporting.ml_run r
JOIN dwh.fact_workout w USING (batch_id)
JOIN dwh.dim_date d USING (date_key)
UNION ALL
SELECT r.model_run_id, r.batch_id, 'heart_rate/' || encode(convert_to(h.user_id,'UTF8'),'hex') || '/' || h.date_key,
       'Fitbit', h.source_batch_id, h.source_period, h.user_id, d.calendar_date,
       NULL, NULL, NULL, h.avg_bpm, h.max_bpm, h.min_bpm, h.sample_count
FROM reporting.ml_run r
JOIN dwh.fact_daily_heart_rate h USING (batch_id)
JOIN dwh.dim_date d USING (date_key);

CREATE OR REPLACE VIEW reporting.csv_ingestion AS
SELECT f.batch_id, count(*) FILTER (WHERE f.source_rows > 0) AS csv_files,
       sum(f.staged_rows) AS csv_rows
FROM reporting.published_batch b JOIN etl.source_file f USING (batch_id)
WHERE f.status = 'loaded'
GROUP BY f.batch_id;

GRANT SELECT ON reporting.ml_run_status, reporting.ml_source_observation, reporting.csv_ingestion TO fitpulse_reporting;
COMMIT;
