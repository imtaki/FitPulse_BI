BEGIN;
WITH parsed AS (
  SELECT s.*, etl.source_integer(age) age_n,
    etl.source_number(calories_burned) calories_n,
    etl.source_integer(max_bpm) max_n,
    etl.source_integer(avg_bpm) avg_n,
    etl.source_integer(resting_bpm) rest_n,
    etl.source_number(session_duration_hours) duration_n,
    etl.source_number(weight_kg) weight_n,
    etl.source_number(height_m) height_n,
    etl.source_number(bmi) bmi_n
  FROM stage.gym_workout_raw s WHERE batch_id = '${BATCH_ID}'::bigint
), rejected AS (
  INSERT INTO raw.gym_workout_reject(batch_id,stage_id,reason_code,raw_payload)
  SELECT batch_id,stage_id, CASE
    WHEN calories_n IS NULL THEN 'INVALID_CALORIES'
    WHEN calories_n < 0 THEN 'NEGATIVE_CALORIES'
    WHEN age_n IS NULL OR age_n NOT BETWEEN 10 AND 120 THEN 'INVALID_AGE'
    WHEN max_n IS NULL OR max_n NOT BETWEEN 30 AND 230 THEN 'INVALID_MAX_BPM'
    WHEN avg_n IS NULL OR avg_n NOT BETWEEN 30 AND 220 THEN 'INVALID_AVG_BPM'
    WHEN rest_n IS NULL OR rest_n NOT BETWEEN 25 AND 150 THEN 'INVALID_RESTING_BPM'
    WHEN duration_n IS NULL OR duration_n <= 0 THEN 'INVALID_DURATION'
    WHEN weight_n IS NULL OR weight_n <= 0 THEN 'INVALID_WEIGHT'
    WHEN height_n IS NULL OR height_n <= 0 THEN 'INVALID_HEIGHT'
    WHEN bmi_n IS NULL OR bmi_n <= 0 THEN 'INVALID_BMI'
    ELSE 'OUTSIDE_STORAGE_RANGE' END, to_jsonb(parsed)
  FROM parsed WHERE calories_n IS NULL OR calories_n < 0 OR age_n IS NULL OR age_n NOT BETWEEN 10 AND 120
    OR max_n IS NULL OR max_n NOT BETWEEN 30 AND 230 OR avg_n IS NULL OR avg_n NOT BETWEEN 30 AND 220
    OR rest_n IS NULL OR rest_n NOT BETWEEN 25 AND 150 OR duration_n IS NULL OR duration_n <= 0
    OR weight_n IS NULL OR weight_n <= 0 OR height_n IS NULL OR height_n <= 0 OR bmi_n IS NULL OR bmi_n <= 0
    OR calories_n > 999999.99 OR duration_n NOT BETWEEN .01 AND 166.6665
    OR weight_n NOT BETWEEN .01 AND 9999.99 OR height_n NOT BETWEEN .01 AND 99.99 OR bmi_n NOT BETWEEN .01 AND 999.99
  ON CONFLICT(batch_id,stage_id) DO NOTHING RETURNING 1
)
INSERT INTO raw.gym_workout(natural_key,batch_id,age,age_band,gender,weight_kg,height_m,bmi,bmi_category,max_bpm,avg_bpm,resting_bpm,duration_minutes,calories_burned,workout_type,experience_level,source_file)
SELECT DISTINCT ON (md5(concat_ws('|',age,gender,weight_kg,height_m,workout_type,calories_burned,session_duration_hours)))
  md5(concat_ws('|',age,gender,weight_kg,height_m,workout_type,calories_burned,session_duration_hours)),batch_id,age_n,
  CASE WHEN age_n<25 THEN '18-24' WHEN age_n<35 THEN '25-34' WHEN age_n<45 THEN '35-44' ELSE '45+' END,
  coalesce(nullif(btrim(gender),''),'Unknown'),weight_n,height_n,bmi_n,
  CASE WHEN bmi_n<18.5 THEN 'Underweight' WHEN bmi_n<25 THEN 'Normal' WHEN bmi_n<30 THEN 'Overweight' ELSE 'Obese' END,
  max_n,avg_n,rest_n,round(duration_n*60,2),calories_n,coalesce(nullif(btrim(workout_type),''),'Unknown'),
  coalesce(nullif(btrim(experience_level),''),'Unknown'),source_file
FROM parsed WHERE calories_n BETWEEN 0 AND 999999.99 AND age_n BETWEEN 10 AND 120 AND max_n BETWEEN 30 AND 230
  AND avg_n BETWEEN 30 AND 220 AND rest_n BETWEEN 25 AND 150 AND duration_n BETWEEN .01 AND 166.6665 AND weight_n BETWEEN .01 AND 9999.99 AND height_n BETWEEN .01 AND 99.99 AND bmi_n BETWEEN .01 AND 999.99
ORDER BY md5(concat_ws('|',age,gender,weight_kg,height_m,workout_type,calories_burned,session_duration_hours)),stage_id
ON CONFLICT(natural_key) DO NOTHING;

DELETE FROM etl.etl_reconciliation WHERE batch_id = '${BATCH_ID}'::bigint
  AND source_name = 'gym';
INSERT INTO etl.etl_reconciliation (batch_id, source_name, stage_count, raw_count, reject_count, status)
SELECT batch.id, 'gym', counts.staged, counts.loaded, counts.rejected,
       CASE WHEN counts.staged = counts.loaded + counts.rejected THEN 'matched' ELSE 'warning' END
FROM (SELECT '${BATCH_ID}'::bigint AS id) AS batch
CROSS JOIN LATERAL (
  SELECT (SELECT count(*) FROM stage.gym_workout_raw WHERE batch_id = batch.id) AS staged,
         (SELECT count(*) FROM raw.gym_workout WHERE batch_id = batch.id) AS loaded,
         (SELECT count(*) FROM raw.gym_workout_reject WHERE batch_id = batch.id) AS rejected
) AS counts;

COMMIT;
