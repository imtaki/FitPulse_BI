-- One trace for each source family in the current dashboard publication.
SELECT w.batch_id, w.workout_source_key, s.stage_id, s.source_file, s.content_hash,
       s.calories_burned AS csv_calories, r.calories_burned AS raw_calories,
       w.calories_burned AS report_calories
FROM reporting.workout w
JOIN raw.gym_workout r ON r.natural_key = w.workout_source_key
JOIN stage.gym_workout_raw s ON s.batch_id = w.source_batch_id AND
  etl.gym_workout_key(s.age,s.gender,s.weight_kg,s.height_m,s.workout_type,s.calories_burned,s.session_duration_hours) = r.natural_key
WHERE NOT EXISTS (SELECT FROM raw.gym_workout_reject x WHERE (x.batch_id,x.stage_id) = (s.batch_id,s.stage_id))
ORDER BY w.workout_source_key,s.stage_id LIMIT 1;

SELECT f.batch_id, f.user_id, f.activity_date, f.source_period, s.stage_id, s.source_file, s.content_hash,
       s.total_steps AS csv_steps, r.total_steps AS raw_steps, f.total_steps AS report_steps
FROM reporting.fitbit_day f
JOIN raw.fitbit_daily_activity r
  ON (r.batch_id,r.user_id,r.activity_date) = (f.source_batch_id,f.user_id,f.activity_date)
JOIN stage.fitbit_daily_activity_raw s ON (s.batch_id,s.id,s.source_period,etl.fitbit_timestamp(s.activity_date)::date) =
  (r.batch_id,r.user_id,r.source_period,r.activity_date)
WHERE NOT EXISTS (SELECT FROM raw.fitbit_reject x WHERE (x.batch_id,x.entity_name,x.stage_id) =
  (s.batch_id,'daily_activity',s.stage_id))
ORDER BY f.user_id,f.activity_date,s.stage_id DESC LIMIT 1;

SELECT f.batch_id, f.fdc_id, d.page_number, d.mongo_doc_id, f.request_hash, food->>'description' AS api_description,
       r.food_description AS raw_description, f.description AS report_description, f.nutrient_name, f.nutrient_amount
FROM reporting.food_snapshot f
JOIN raw.food_snapshot_item r USING (batch_id,request_hash,fdc_id)
JOIN etl.food_response_documents d ON d.mongo_doc_id = r.mongo_doc_id
CROSS JOIN LATERAL jsonb_array_elements(d.response_json->'foods') AS food
WHERE etl.source_number(food->>'fdcId') = f.fdc_id
ORDER BY f.fdc_id,d.page_number,f.nutrient_name LIMIT 1;
