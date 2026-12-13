    quality_passed := etl.check_batch(master_batch);
    publish_batch := quality_passed AND '${J90_PUBLISH}'::boolean;
    IF publish_batch THEN
      INSERT INTO etl.etl_watermark (source_name,watermark_key,watermark_value,batch_id)
      SELECT source_name, source_period, content_hash, batch_id FROM etl.source_file
      WHERE batch_id=master_batch AND status='loaded' AND source_period <> ''
      ON CONFLICT (source_name,watermark_key) DO UPDATE SET watermark_value=excluded.watermark_value,
        batch_id=excluded.batch_id, updated_at=clock_timestamp()
      WHERE etl.etl_watermark.watermark_value IS DISTINCT FROM excluded.watermark_value;
    ELSE
      SELECT coalesce(jsonb_agg(to_jsonb(l)), '[]') INTO gate_logs
      FROM etl.etl_log l WHERE batch_id=master_batch
        AND job_name IN ('J06','J07','J08','J09','J10','J12');
      SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]') INTO gate_counts
      FROM etl.etl_reconciliation r WHERE batch_id=master_batch;
      SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]') INTO gym_rejects
      FROM raw.gym_workout_reject r WHERE batch_id=master_batch;
      SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]') INTO other_rejects
      FROM raw.fitbit_reject r WHERE batch_id=master_batch;
      -- A caught exception rolls back shared facts while retaining the diagnostics in local variables.
      RAISE EXCEPTION USING ERRCODE = 'FP012', MESSAGE = 'Publication skipped';
    END IF;
  EXCEPTION WHEN SQLSTATE 'FP012' THEN
    INSERT INTO raw.gym_workout_reject
    SELECT * FROM jsonb_populate_recordset(NULL::raw.gym_workout_reject, gym_rejects) ON CONFLICT DO NOTHING;
    INSERT INTO raw.fitbit_reject
    SELECT * FROM jsonb_populate_recordset(NULL::raw.fitbit_reject, other_rejects) ON CONFLICT DO NOTHING;
    DELETE FROM etl.etl_reconciliation WHERE batch_id=master_batch;
    INSERT INTO etl.etl_log
    SELECT * FROM jsonb_populate_recordset(NULL::etl.etl_log, gate_logs) ON CONFLICT DO NOTHING;
    INSERT INTO etl.etl_reconciliation
    SELECT * FROM jsonb_populate_recordset(NULL::etl.etl_reconciliation, gate_counts);
  END;
  UPDATE etl.etl_batch SET status=CASE WHEN quality_passed THEN 'succeeded' ELSE 'failed' END,
    published=publish_batch, finished_at=clock_timestamp()
  WHERE batch_id=master_batch;
END
$warehouse$;
