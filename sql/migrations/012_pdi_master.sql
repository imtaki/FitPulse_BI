BEGIN;

CREATE TABLE IF NOT EXISTS etl.pdi_csv_count (
  batch_id bigint NOT NULL REFERENCES etl.etl_batch ON DELETE CASCADE,
  source_period text,
  source_name text NOT NULL,
  source_rows bigint NOT NULL
);

CREATE OR REPLACE FUNCTION etl.start_master(run text, resume boolean, settings jsonb)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE batch bigint;
BEGIN
  IF resume THEN
    UPDATE etl.etl_batch SET status='running', finished_at=NULL
    WHERE run_id=run AND status IN ('failed','running') AND NOT published
      AND summary_json - 'trigger' = settings - 'trigger'
      AND batch_id = (SELECT max(batch_id) FROM etl.etl_batch)
    RETURNING batch_id INTO batch;
    IF batch IS NULL THEN
      RAISE EXCEPTION 'Resume requires the latest failed or interrupted run and its original parameters.';
    END IF;
  ELSE
    IF EXISTS (SELECT FROM etl.etl_batch WHERE published AND summary_json ? 'fixtures'
      AND summary_json->'fixtures' <> settings->'fixtures') THEN
      RAISE EXCEPTION 'Fixture and full publications require separate warehouse databases.';
    END IF;
    INSERT INTO etl.etl_batch (run_id,status,summary_json)
    VALUES (run,'running',settings) RETURNING batch_id INTO batch;
  END IF;
  RETURN batch;
END
$$;

CREATE OR REPLACE FUNCTION etl.master_source(batch bigint, phase text, period text, manifest jsonb, completed boolean)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  source record;
  staged bigint;
  expected bigint;
  original_hash text;
BEGIN
  FOR source IN SELECT f.* FROM jsonb_to_recordset(manifest) AS f(phase text, source text, path text, hash text)
    WHERE f.phase=master_source.phase
  LOOP
    SELECT content_hash INTO original_hash FROM etl.source_file
      WHERE batch_id=batch AND source_name=source.source AND source_period=period AND status='loaded';
    IF original_hash IS NOT NULL AND original_hash <> source.hash THEN
      RAISE EXCEPTION 'Source changed for a completed batch. Start a new batch (%).', source.source;
    END IF;
    IF completed THEN
      SELECT source_rows INTO STRICT expected FROM etl.pdi_csv_count
      WHERE batch_id=batch AND coalesce(source_period,'')=period AND source_name=source.source;
      EXECUTE format('SELECT count(*) FROM stage.%I WHERE batch_id=$1%s', source.source,
        CASE WHEN period='' THEN '' ELSE ' AND source_period=$2' END)
        INTO staged USING batch,period;
      IF staged <> expected THEN
        RAISE EXCEPTION 'Stage count mismatch for %: expected %, found %', source.source, expected, staged;
      END IF;
      INSERT INTO etl.source_file (batch_id,run_id,source_name,source_period,source_path,content_hash,source_rows,staged_rows,status)
      SELECT batch,run_id,source.source,period,source.path,source.hash,expected,staged,'loaded'
      FROM etl.etl_batch WHERE batch_id=batch
      ON CONFLICT (batch_id,source_name,source_period,source_path,content_hash)
      DO UPDATE SET source_rows=excluded.source_rows,staged_rows=excluded.staged_rows,status=excluded.status;
    ELSE
      DELETE FROM etl.pdi_csv_count WHERE batch_id=batch AND coalesce(source_period,'')=period AND source_name=source.source;
      EXECUTE format('DELETE FROM stage.%I WHERE batch_id=$1%s', source.source,
        CASE WHEN period='' THEN '' ELSE ' AND source_period=$2' END) USING batch,period;
    END IF;
  END LOOP;
  IF completed THEN
    INSERT INTO etl.etl_log (batch_id,job_name,transformation_name,level,message,details_json)
    VALUES (batch,left(phase,3),replace(phase,'_','/'),'INFO','Completed',jsonb_build_object('SOURCE_PERIOD',period));
  END IF;
END
$$;

COMMIT;
