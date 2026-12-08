WITH batch AS (
  SELECT batch_id FROM etl.etl_batch WHERE batch_id = :'batch'::bigint AND published AND status = 'succeeded'
), observations AS (
  SELECT 0 AS population, '' AS key, 0 AS day, concat_ws(E'\t', 'batch', batch_id) AS row
  FROM batch
  UNION ALL
  SELECT 1, workout_source_key, 0,
    concat_ws(E'\t', 'workout', encode(convert_to(workout_source_key,'UTF8'),'hex'),
      coalesce(age::text,'?'), coalesce(weight_kg::text,'?'), coalesce(height_m::text,'?'),
      coalesce(resting_bpm::text,'?'),
      CASE WHEN t.code IN ('cardio','hiit','strength','yoga') THEN t.code ELSE 'unknown' END,
      coalesce(calories_burned::text,'?'), experience_level,
      coalesce(max_bpm::text,'?'), coalesce(avg_bpm::text,'?'), coalesce(duration_minutes::text,'?'))
  FROM batch JOIN dwh.fact_workout USING (batch_id)
  JOIN dwh.dim_workout_type t USING (workout_type_key)
  UNION ALL
  SELECT 2, user_id, date_key,
    concat_ws(E'\t', 'heart_rate', encode(convert_to(user_id,'UTF8'),'hex'), date_key,
              avg_bpm, min_bpm, max_bpm, sample_count)
  FROM batch JOIN dwh.fact_daily_heart_rate USING (batch_id)
  UNION ALL
  SELECT 3, user_id, date_key,
    concat_ws(E'\t', 'activity', encode(convert_to(user_id,'UTF8'),'hex'), date_key,
              total_steps, total_distance, very_active_minutes, fairly_active_minutes,
              lightly_active_minutes, sedentary_minutes, calories)
  FROM batch JOIN dwh.fact_daily_activity USING (batch_id)
)
SELECT row FROM observations ORDER BY population, key COLLATE "C", day;
