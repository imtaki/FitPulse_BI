SELECT etl.check_batch(:batch) AS quality_passed \gset
SELECT :'quality_passed'::boolean AND :publish = 1 AS publish_batch \gset
\if :publish_batch
  INSERT INTO etl.etl_watermark (source_name,watermark_key,watermark_value,batch_id)
  SELECT source_name, source_period, content_hash, batch_id FROM etl.source_file
  WHERE batch_id=:batch AND status='loaded' AND source_period <> ''
  ON CONFLICT (source_name,watermark_key) DO UPDATE SET watermark_value=excluded.watermark_value,
    batch_id=excluded.batch_id, updated_at=clock_timestamp()
  WHERE etl.etl_watermark.watermark_value IS DISTINCT FROM excluded.watermark_value;
\else
  -- Keep diagnostics while discarding changes to shared raw winners and facts.
  SELECT coalesce(jsonb_agg(to_jsonb(l)), '[]') AS gate_logs
  FROM etl.etl_log l WHERE batch_id=:batch
    AND job_name IN ('J06','J07','J08','J09','J10','J12') \gset
  SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]') AS gate_counts
  FROM etl.etl_reconciliation r WHERE batch_id=:batch \gset
  SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]') AS gym_rejects
  FROM raw.gym_workout_reject r WHERE batch_id=:batch \gset
  SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]') AS other_rejects
  FROM raw.fitbit_reject r WHERE batch_id=:batch \gset
  ROLLBACK TO warehouse;
  INSERT INTO raw.gym_workout_reject
  SELECT * FROM jsonb_populate_recordset(NULL::raw.gym_workout_reject, :'gym_rejects') ON CONFLICT DO NOTHING;
  INSERT INTO raw.fitbit_reject
  SELECT * FROM jsonb_populate_recordset(NULL::raw.fitbit_reject, :'other_rejects') ON CONFLICT DO NOTHING;
  DELETE FROM etl.etl_reconciliation WHERE batch_id=:batch;
  INSERT INTO etl.etl_log
  SELECT * FROM jsonb_populate_recordset(NULL::etl.etl_log, :'gate_logs') ON CONFLICT DO NOTHING;
  INSERT INTO etl.etl_reconciliation
  SELECT * FROM jsonb_populate_recordset(NULL::etl.etl_reconciliation, :'gate_counts');
\endif
UPDATE etl.etl_batch SET status=CASE WHEN :'quality_passed'::boolean THEN 'succeeded' ELSE 'failed' END,
  published=:'publish_batch'::boolean, finished_at=clock_timestamp()
WHERE batch_id=:batch
RETURNING status;
COMMIT;
