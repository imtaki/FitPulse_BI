INSERT INTO etl.etl_batch (batch_id, run_id, status)
VALUES (:batch, 'weka-acceptance-' || :batch, 'running');

INSERT INTO stage.gym_workout_raw
  (batch_id,run_id,source_file,content_hash,age,gender,weight_kg,height_m,max_bpm,avg_bpm,resting_bpm,
   session_duration_hours,calories_burned,workout_type,experience_level,bmi)
SELECT :batch, 'weka-acceptance', 'ml-fixture.csv', 'ml-fixture', 24+n%21, 'Unknown', 60+n%27, round(1.65+n%14/100.0,2),
       174+n%14, 131+n%13, 61+n%12, round(0.6+n/100.0,2),
       5*(60+n%27)+3*(61+n%12)+70*(n%3)+n%5,
       (ARRAY['Yoga','Cardio','Strength'])[n%3+1], n%3+1, round(23+n%13/10.0,1)
FROM generate_series(1,63) AS fixture(n);

INSERT INTO stage.fitbit_heartrate_raw
  (batch_id,run_id,source_period,source_file,content_hash,id,time,value)
SELECT :batch, 'weka-acceptance', 'period1', 'ml-hr.csv', 'ml-hr', 'fixture-user',
       to_char(date '2024-01-01'+n, 'MM/DD/YYYY') || ' 1:00:00 AM',
       CASE WHEN n = 12 THEN 205 ELSE 60+n END
FROM generate_series(1,12) AS fixture(n);

INSERT INTO stage.fitbit_daily_activity_raw
  (batch_id,run_id,source_period,source_file,content_hash,id,activity_date,total_steps,total_distance,
   very_active_minutes,fairly_active_minutes,lightly_active_minutes,sedentary_minutes,calories)
VALUES (:batch,'weka-acceptance','period1','ml-activity.csv','activity','fixture-user','01/02/2024',
        '5000','2','10','20','30','900','1500');

-- load: J06
-- load: J07
-- load: J09
-- load: J10

-- Exercise defensive checks with deliberately inconsistent canonical fixtures.
WITH keys AS (
  SELECT workout_source_key, row_number() OVER (ORDER BY workout_source_key) AS n
  FROM dwh.fact_workout WHERE batch_id = :batch
)
UPDATE dwh.fact_workout w SET
  max_bpm = CASE n WHEN 1 THEN 260 WHEN 2 THEN 110 ELSE max_bpm END,
  avg_bpm = CASE n WHEN 3 THEN 205 ELSE avg_bpm END,
  duration_minutes = CASE n WHEN 4 THEN 300 WHEN 5 THEN -2 ELSE duration_minutes END,
  age = CASE WHEN n = 6 THEN NULL ELSE age END,
  calories_burned = CASE WHEN n = 7 THEN NULL ELSE calories_burned END,
  experience_level = CASE WHEN n = 8 THEN 'Unknown' ELSE experience_level END
FROM keys WHERE w.workout_source_key = keys.workout_source_key AND w.batch_id = :batch;

UPDATE dwh.fact_workout SET max_bpm = 215
WHERE batch_id = :batch AND avg_bpm = 205;
UPDATE etl.etl_batch SET status = 'succeeded', published = true WHERE batch_id = :batch;
