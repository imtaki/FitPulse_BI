BEGIN;

ALTER TABLE etl.api_audit ADD COLUMN IF NOT EXISTS response_rows bigint;

CREATE OR REPLACE FUNCTION etl.check_batch(candidate bigint) RETURNS boolean
LANGUAGE plpgsql AS $$
DECLARE
  passed boolean;
BEGIN
  WITH required_files(source_name, source_period, minimum) AS (
    VALUES ('gym_workout_raw', '', 1), ('exercise_catalog_raw', '', 1),
           ('fitbit_daily_activity_raw', 'period1', 1), ('fitbit_daily_activity_raw', 'period2', 1),
           ('fitbit_sleep_day_raw', 'period1', 0), ('fitbit_sleep_day_raw', 'period2', 0),
           ('fitbit_heartrate_raw', 'period1', 0), ('fitbit_heartrate_raw', 'period2', 0),
           ('fitbit_weight_log_raw', 'period1', 0), ('fitbit_weight_log_raw', 'period2', 0)
  ), matches AS (
    SELECT r.*, f.source_rows, f.staged_rows, f.loaded_at
    FROM required_files r
    LEFT JOIN etl.source_file f ON f.batch_id = candidate AND f.status = 'loaded'
      AND (f.source_name, f.source_period) = (r.source_name, r.source_period)
  ), counts AS (
    SELECT 'required_csv' AS name, 'critical' AS severity, 0::bigint AS expected,
           count(*) FILTER (WHERE source_rows IS NULL OR source_rows < minimum) AS actual
    FROM matches
    UNION ALL SELECT 'required_api', 'critical', 0, (count(*) = 0)::int
    FROM raw.food_snapshot_item WHERE batch_id = candidate
    UNION ALL SELECT 'required_facts', 'critical', 0,
      (NOT EXISTS (SELECT FROM dwh.fact_workout WHERE batch_id = candidate))::int
      + (NOT EXISTS (SELECT FROM dwh.fact_daily_activity WHERE batch_id = candidate))::int
      + (NOT EXISTS (SELECT FROM dwh.fact_food_snapshot WHERE batch_id = candidate))::int
    UNION ALL SELECT 'nulls', 'critical', 0, count(*) FROM dwh.fact_workout
      WHERE batch_id = candidate AND (duration_minutes IS NULL OR calories_burned IS NULL)
    UNION ALL SELECT 'keys', 'critical', 0, count(*) FROM dwh.fact_daily_activity
      WHERE batch_id = candidate AND (date_key = 0 OR btrim(user_id) = '')
    UNION ALL SELECT 'uniqueness', 'critical', 0, count(*) - count(DISTINCT (user_id,date_key))
      FROM dwh.fact_daily_activity WHERE batch_id = candidate
    UNION ALL SELECT 'ranges', 'critical', 0,
      (SELECT count(*) FROM dwh.fact_workout WHERE batch_id = candidate
       AND (duration_minutes <= 0 OR calories_burned < 0 OR age NOT BETWEEN 10 AND 120))
      + (SELECT count(*) FROM dwh.fact_daily_activity WHERE batch_id = candidate AND (total_steps < 0 OR calories < 0))
      + (SELECT count(*) FROM dwh.fact_daily_sleep WHERE batch_id = candidate AND total_minutes_asleep > total_time_in_bed)
    UNION ALL SELECT 'scd2', 'critical', 0, count(*) FROM (
      SELECT valid_from, valid_to, row_number() OVER profile AS version,
             lag(valid_to) OVER profile AS preceding_end
      FROM dwh.dim_user_profile_scd WHERE batch_id = candidate
      WINDOW profile AS (PARTITION BY user_id ORDER BY valid_from)
    ) intervals WHERE valid_to <= valid_from OR (version > 1 AND preceding_end IS DISTINCT FROM valid_from)
    UNION ALL SELECT 'freshness', 'warning', 0,
      (SELECT count(*) FROM matches WHERE loaded_at < now() - interval '24 hours')
      + (SELECT count(*) FROM etl.food_response_documents
         WHERE batch_id = candidate AND fetched_at < now() - interval '24 hours')
    UNION ALL SELECT 'quarantined_rows', 'warning', 0, coalesce(sum(reject_count),0)::bigint
      FROM etl.etl_reconciliation WHERE batch_id = candidate
  ), results AS (
    SELECT name, severity, expected, actual,
      CASE WHEN actual = expected THEN 'pass' WHEN severity = 'warning' THEN 'warning' ELSE 'fail' END AS status,
      '{}'::jsonb AS context
    FROM counts
    UNION ALL
    SELECT 'source_to_stage', 'critical', coalesce(source_rows, minimum), coalesce(staged_rows, 0),
      CASE WHEN source_rows IS NULL OR source_rows <> staged_rows THEN 'fail' ELSE 'pass' END,
      jsonb_build_object('source',source_name,'entity',source_name,'period',source_period)
    FROM matches
    UNION ALL
    SELECT 'source_to_stage', 'critical', coalesce(a.response_rows, 0),
      coalesce(jsonb_array_length(d.response_json->'foods'), 0),
      CASE WHEN a.response_rows IS NULL OR a.response_rows IS DISTINCT FROM
        jsonb_array_length(d.response_json->'foods') THEN 'fail' ELSE 'pass' END,
      jsonb_build_object('source','usda','entity','food_page','page',page_number,'request_hash',request_hash)
    FROM (SELECT * FROM etl.api_audit WHERE batch_id = candidate AND source_name = 'usda') a
    FULL JOIN (SELECT * FROM etl.food_response_documents WHERE batch_id = candidate) d
      USING (batch_id, request_hash, page_number)
    UNION ALL
    SELECT 'reconciliation', CASE WHEN status = 'warning' THEN 'warning' ELSE 'critical' END, 0,
      CASE WHEN status = 'warning' THEN excluded_count
        ELSE abs(coalesce(source_count, stage_count) - stage_count)
          + abs(stage_count - represented_count - reject_count - excluded_count)
          + unaccounted_count + abs(snapshot_raw_count - snapshot_dwh_count) END,
      CASE status WHEN 'matched' THEN 'pass' WHEN 'mismatch' THEN 'fail' ELSE 'warning' END,
      jsonb_build_object('source',source_name,'entity',source_name,'stage',stage_count,'raw',raw_count,
        'fact',dwh_count,'rejected',reject_count,'excluded',excluded_count,'reason',exclusion_reason,
        'snapshot_raw',snapshot_raw_count,'snapshot_fact',snapshot_dwh_count,
        'source_rows',source_count,'unaccounted',unaccounted_count)
    FROM etl.etl_reconciliation WHERE batch_id = candidate
  ), written AS (
    INSERT INTO etl.etl_log (batch_id, job_name, level, message, details_json)
    SELECT candidate, 'J12', CASE status WHEN 'fail' THEN 'ERROR' WHEN 'warning' THEN 'WARN' ELSE 'INFO' END,
           name, context || jsonb_build_object('severity',severity,'status',status,'expected',expected,'actual',actual)
    FROM results
    RETURNING level
  )
  SELECT bool_and(level <> 'ERROR') INTO passed FROM written;

  RETURN passed;
END;
$$;

COMMIT;
