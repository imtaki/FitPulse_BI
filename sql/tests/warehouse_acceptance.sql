SET TIME ZONE 'America/Los_Angeles';

CREATE FUNCTION pg_temp.require(condition boolean, failure text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF condition IS DISTINCT FROM true THEN RAISE EXCEPTION '%', failure; END IF;
END;
$$;

SELECT pg_temp.require(NOT EXISTS (SELECT FROM etl.etl_batch), 'Acceptance tests require an empty migrated database');

SELECT pg_temp.require(NOT EXISTS (
  SELECT FROM (VALUES
    (' 2/29/2016 ', timestamp '2016-02-29 00:00:00'),
    ('2/29/2016 12:00:00 aM', timestamp '2016-02-29 00:00:00'),
    ('2/29/2016 12:00:00 pm', timestamp '2016-02-29 12:00:00'),
    ('2/29/2016 1:59:59 PM', timestamp '2016-02-29 13:59:59'),
    ('2/29/2015', NULL), ('2/29/2016 0:00:00 AM', NULL),
    ('2/29/2016 13:00:00 PM', NULL), ('2/29/2016 1:60:00 AM', NULL),
    ('2/29/2016 1:00:60 AM', NULL), ('2/29/2016  1:00:00 PM', NULL),
    ('2016-02-29', NULL), (NULL, NULL)
  ) AS samples(input, expected)
  WHERE etl.fitbit_timestamp(input) IS DISTINCT FROM expected
), 'Fitbit timestamp parsing');
SELECT pg_temp.require(NOT EXISTS (
  SELECT FROM (VALUES
    (' -2147483648 ', '-2147483648'::integer), ('+2147483647', 2147483647),
    ('0000000001', 1), ('-2147483649', NULL), ('2147483648', NULL),
    ('00000000001', NULL), ('1.0', NULL), ('abc', NULL), (NULL, NULL)
  ) AS samples(input, expected)
  WHERE etl.source_integer(input) IS DISTINCT FROM expected
), 'Source integer parsing and overflow');

-- FP-030: Every threshold, normalization, and explicit unknown.
SELECT pg_temp.require(
  ARRAY(SELECT dwh.age_band(v) FROM unnest(ARRAY[NULL,9,10,17,18,24,25,34,35,44,45,120,121]) a(v))
  = ARRAY['Unknown','Unknown','Under 18','Under 18','18-24','18-24','25-34','25-34','35-44','35-44','45+','45+','Unknown'],
  'Age boundaries');
SELECT pg_temp.require(
  ARRAY(SELECT dwh.bmi_category(v) FROM unnest(ARRAY[NULL,0,18.49,18.5,24.99,25,29.99,30]) a(v))
  = ARRAY['Unknown','Unknown','Underweight','Normal','Normal','Overweight','Overweight','Obese'],
  'BMI boundaries');
SELECT pg_temp.require(
  ARRAY(SELECT dwh.activity_band(v) FROM unnest(ARRAY[NULL,-1,0,4999,5000,9999,10000]) a(v))
  = ARRAY['Unknown','Unknown','Under 5,000','Under 5,000','5,000-9,999','5,000-9,999','10,000+'],
  'Activity boundaries');
SELECT pg_temp.require(
  dwh.segment_key(25, ' f ', 24, 'Unknown') = dwh.segment_key(25, 'Female', 24, 'Unknown')
  AND dwh.segment_key(NULL, '', NULL, 'Unknown') = 0
  AND (SELECT calendar_date IS NULL FROM dwh.dim_date WHERE date_key = 0),
  'Conformed gender and explicit unknown members');

INSERT INTO etl.etl_batch (run_id, status)
VALUES ('warehouse-full', 'running'), ('warehouse-late', 'running'), ('warehouse-failed', 'running');

INSERT INTO stage.gym_workout_raw
  (batch_id,run_id,source_file,content_hash,age,gender,weight_kg,height_m,max_bpm,avg_bpm,resting_bpm,
   session_duration_hours,calories_burned,workout_type,experience_level,bmi)
VALUES (1,'warehouse-full','gym.csv','gym','28',' f ','78','1.8','180','130','60','1.2','450','High Intensity Interval Training','2','24'),
       (1,'warehouse-full','gym.csv','gym','28',' f ','78','1.8','180','130','60','1.2','450','High Intensity Interval Training','2','24'),
       (1,'warehouse-full','gym.csv','gym','29',NULL,'70','1.8','180','130','60','1','400','hiit',NULL,'23'),
       (1,'warehouse-full','gym.csv','gym','28',' f ','78','1.8','180','130','60','1.2','-1','High Intensity Interval Training','2','24');
INSERT INTO etl.source_file
  (batch_id,run_id,source_name,source_path,content_hash,source_rows,staged_rows,status)
VALUES (1,'warehouse-full','gym_workout_raw','gym.csv','gym',4,4,'loaded');

INSERT INTO stage.exercise_catalog_raw
  (batch_id,run_id,source_file,content_hash,title,type,body_part,equipment,level,source_row_id)
VALUES (1,'warehouse-full','exercise.csv','exercise','HIIT','Cardio','Legs','Mat','Beginner','1');

INSERT INTO stage.fitbit_weight_log_raw
  (batch_id,run_id,source_period,source_file,content_hash,id,date,weight_kg,bmi,is_manual_report,log_id)
VALUES (1,'warehouse-full','period1','weight.csv','w','u','1/1/2024 12:00:00 PM','70.0000000000001','22.0000000000001','true','first'),
       (1,'warehouse-full','period1','weight.csv','w','u','1/2/2024 12:00:00 PM','70','22','true','repeat'),
       (1,'warehouse-full','period2','weight.csv','w','u','1/4/2024 12:00:00 PM','82','27','true','change'),
       (1,'warehouse-full','period1','weight.csv','w','other','1/6/2024','50',NULL,'false','unknown-bmi'),
       (1,'warehouse-full','period2','weight.csv','w','other','1/7/2024','50',NULL,'false','unknown-bmi-repeat');

INSERT INTO stage.fitbit_daily_activity_raw
  (batch_id,run_id,source_period,source_file,content_hash,id,activity_date,total_steps,total_distance,
   very_active_minutes,fairly_active_minutes,lightly_active_minutes,sedentary_minutes,calories)
VALUES (1,'warehouse-full','period1','activity.csv','a','u','1/1/2024','4999','2.00012345678901234','0','0','30','900','200'),
       (1,'warehouse-full','period1','activity.csv','a','u','1/3/2024','5000','2','0','0','30','900','220'),
       (1,'warehouse-full','period2','activity.csv','a','u','1/3/2024','10000','3','0','0','30','900','230'),
       (1,'warehouse-full','period2','activity.csv','a','u','1/4/2024','3000','2','0','0','30','900','240'),
       (1,'warehouse-full','period2','activity.csv','a','u','1/5/2024','6000','2','0','0','30','900','250'),
       (1,'warehouse-full','period2','activity.csv','a','u','1/6/2024','-1','2','0','0','30','900','260');

INSERT INTO stage.fitbit_sleep_day_raw
  (batch_id,run_id,source_period,source_file,content_hash,id,sleep_day,total_sleep_records,total_minutes_asleep,total_time_in_bed)
VALUES (1,'warehouse-full','period1','sleep.csv','s','u','1/3/2024','1','420','460'),
       (1,'warehouse-full','period2','sleep.csv','s','other','1/5/2024','1','390','420'),
       (1,'warehouse-full','period2','sleep.csv','s','u','1/5/2024','1','480','420');

INSERT INTO stage.fitbit_heartrate_raw
  (batch_id,run_id,source_period,source_file,content_hash,id,time,value)
VALUES (1,'warehouse-full','period1','heart.csv','h','u','1/3/2024 1:00:00 AM','70'),
       (1,'warehouse-full','period2','heart.csv','h','u','1/3/2024 1:00:00 AM','70'),
       (1,'warehouse-full','period2','heart.csv','h','u','1/3/2024 1:00:00 AM','72'),
       (1,'warehouse-full','period2','heart.csv','h','u','1/3/2024 1:00:01 AM','88'),
       (1,'warehouse-full','period2','heart.csv','h','u','1/3/2024 1:00:02 AM','280');

INSERT INTO etl.food_response_documents VALUES
  ('mongo-a',1,'request',1,200,'Food','{"foods":[
    {"fdcId":10,"description":"First name","foodNutrients":[
      {"nutrientName":"Fiber","unitName":"g","value":2},
      {"nutrientName":"Fiber","unitName":"mg","value":2000},
      {"nutrientName":"Energy","unitName":"KCAL"}]},
    {"fdcId":11,"description":"Reported zero","foodNutrients":[{"nutrientName":"Fiber","unitName":"G","value":0}]},
    {"fdcId":12,"description":"Empty nutrients"}]}','2025-01-01 01:00Z');

-- load: J05 1
-- load: J06 1
-- load: J07 1
-- load: J08 1
-- load: J09 1
-- load: J10 1

CREATE TEMP TABLE first_profiles AS SELECT * FROM dwh.dim_user_profile_scd;
CREATE TEMP TABLE first_food AS SELECT * FROM dwh.fact_food_snapshot;
CREATE TEMP TABLE first_workout AS SELECT * FROM dwh.fact_workout;
CREATE TEMP TABLE first_activity AS SELECT * FROM dwh.fact_daily_activity;
CREATE TEMP TABLE first_dimension_counts AS
SELECT (SELECT count(*) FROM dwh.dim_date) AS dates,
       (SELECT count(*) FROM dwh.dim_demographic_segment) AS segments,
       (SELECT count(*) FROM dwh.dim_workout_type) AS workout_types,
       (SELECT count(*) FROM dwh.dim_exercise) AS exercises,
       (SELECT count(*) FROM dwh.dim_food) AS foods,
       (SELECT count(*) FROM dwh.user_profile_version) AS profiles;

-- load: J05 1
-- load: J09 1
-- load: J10 1

SELECT pg_temp.require(
  (SELECT ROW(dates, segments, workout_types, exercises, foods, profiles) FROM first_dimension_counts)
  = ROW((SELECT count(*) FROM dwh.dim_date), (SELECT count(*) FROM dwh.dim_demographic_segment),
        (SELECT count(*) FROM dwh.dim_workout_type), (SELECT count(*) FROM dwh.dim_exercise),
        (SELECT count(*) FROM dwh.dim_food), (SELECT count(*) FROM dwh.user_profile_version)),
  'Dimension replay changed counts');
SELECT pg_temp.require(
  NOT EXISTS (SELECT * FROM first_profiles EXCEPT SELECT * FROM dwh.dim_user_profile_scd)
  AND NOT EXISTS (SELECT * FROM first_activity EXCEPT SELECT * FROM dwh.fact_daily_activity)
  AND NOT EXISTS (SELECT * FROM first_workout EXCEPT SELECT * FROM dwh.fact_workout)
  AND NOT EXISTS (SELECT * FROM first_food EXCEPT SELECT * FROM dwh.fact_food_snapshot),
  'Exact replay changed fact or profile keys');
SELECT pg_temp.require(
  (SELECT min(calendar_date) = '2024-01-01' AND max(calendar_date) = '2025-12-31'
          AND count(calendar_date) = 731 FROM dwh.dim_date),
  'Calendar covers complete event years independently of session time zone');

-- FP-031: The previous interval closes exactly at the next event; repeats are not versions.
SELECT pg_temp.require(
  (SELECT count(*) = 2 AND count(*) FILTER (WHERE is_current) = 1
   FROM dwh.dim_user_profile_scd WHERE user_id = 'u')
  AND (SELECT valid_to = '2024-01-04 12:00Z'
       FROM dwh.dim_user_profile_scd WHERE user_id = 'u' AND weight_kg = 70)
  AND (SELECT count(*) = 1 AND min(segment_key) = 0
       FROM dwh.dim_user_profile_scd WHERE user_id = 'other')
  AND dwh.profile_at(1, 'u', '2024-01-04 11:59:59Z') = dwh.profile_at(1, 'u', '2024-01-02 12:00Z')
  AND dwh.profile_at(1, 'u', '2024-01-04 12:00Z') <> dwh.profile_at(1, 'u', '2024-01-04 11:59:59Z'),
  'Initial SCD2 version boundaries or unchanged repetitions');

-- FP-032/033: A matching workout label is not evidence of an exercise.
SELECT pg_temp.require(
  (SELECT count(*) = 2 AND count(DISTINCT workout_type_key) = 1 AND max(workout_type_key) > 0
     AND bool_and(date_key = 0 AND exercise_key = 0) AND sum(duration_minutes) = 132
     AND sum(calories_burned) = 850 FROM dwh.fact_workout)
  AND (SELECT count(*) = 1 FROM dwh.dim_exercise WHERE title = 'Hiit')
  AND (SELECT s.gender = 'Unknown' AND w.experience_level = 'Unknown'
       FROM dwh.fact_workout w JOIN dwh.dim_demographic_segment s USING (segment_key) WHERE age = 29),
  'Workout grain, units, conformed types and unknown mapping');
INSERT INTO dwh.gym_exercise_mapping
SELECT workout_source_key, (SELECT exercise_key FROM dwh.dim_exercise WHERE title = 'Hiit'),
       'fixture reviewer', 'Synthetic source key documented by fixture'
FROM dwh.fact_workout WHERE age = 28;
-- load: J10 1
SELECT pg_temp.require((SELECT count(*) = 1 FROM dwh.fact_workout WHERE exercise_key > 0),
  'Reviewed mapping resolved exactly one workout');
SELECT pg_temp.require(
  dwh.register_model('TestAlgorithm', '{"depth":3,"scale":true}', 'training-hash', 17, '1')
  = dwh.register_model('TestAlgorithm', '{"scale":true,"depth":3}', 'training-hash', 17, '1')
  AND dwh.register_model('TestAlgorithm', '{"depth":4}', 'training-hash', 17, '1')
  <> dwh.register_model('TestAlgorithm', '{"depth":3,"scale":true}', 'training-hash', 17, '1'),
  'Model configuration identity and replay');
INSERT INTO dwh.model_run
SELECT 1, 'fixture-model', model_key FROM dwh.dim_model WHERE configuration = '{"depth":4}';

-- FP-034: source/clean/raw/fact counts include rejected and excluded input.
SELECT pg_temp.require((SELECT ROW(source_count, stage_count, raw_count, dwh_count, reject_count, represented_count, excluded_count)
  = ROW(4::bigint,4::bigint,2::bigint,2::bigint,1::bigint,2::bigint,1::bigint)
  FROM etl.etl_reconciliation WHERE batch_id = 1 AND source_name = 'gym'), 'Gym reconciliation');
SELECT pg_temp.require(
  (SELECT jsonb_object_agg(source_name, jsonb_build_array(stage_count,raw_count,dwh_count,reject_count,represented_count,excluded_count))
   FROM etl.etl_reconciliation WHERE batch_id = 1 AND source_name LIKE 'fitbit/%')
  = '{"fitbit/daily_activity":[6,4,4,1,4,1],"fitbit/sleep_day":[3,2,2,1,2,0],
       "fitbit/heartrate":[5,1,1,1,2,2],"fitbit/weight_log":[5,5,5,0,5,0]}'::jsonb,
  'Fitbit overlap, raw samples, fact counts and rejections');
SELECT pg_temp.require((SELECT avg_bpm = 80 AND sample_count = 2 FROM dwh.fact_daily_heart_rate),
  'Heart rate must aggregate the winning period at daily grain');
SELECT pg_temp.require(
  (SELECT profile_key = 0 FROM dwh.fact_daily_activity WHERE date_key = 20240101)
  AND (SELECT f.profile_key = p.profile_key FROM dwh.fact_daily_activity f
       JOIN dwh.dim_user_profile_scd p USING (batch_id, user_id, profile_key)
       WHERE f.date_key = 20240104 AND p.weight_kg = 70)
  AND (SELECT f.profile_key = p.profile_key FROM dwh.fact_daily_activity f
       JOIN dwh.dim_user_profile_scd p USING (batch_id, user_id, profile_key)
       WHERE f.date_key = 20240105 AND p.weight_kg = 82),
  'Daily UTC lookup is independent of the database time zone');

DO $$
BEGIN
  BEGIN
    UPDATE dwh.fact_workout SET exercise_key = -123;
    RAISE EXCEPTION 'Orphan exercise key accepted';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;
  BEGIN
    INSERT INTO dwh.fact_daily_activity SELECT * FROM dwh.fact_daily_activity LIMIT 1;
    RAISE EXCEPTION 'Duplicate user/day fact accepted';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
END;
$$;

SELECT pg_temp.require(NOT EXISTS (SELECT FROM reporting.kpi), 'Unpublished facts leaked');
UPDATE etl.etl_batch SET status = 'succeeded', published = true, finished_at = now() WHERE batch_id = 1;

-- FP-035: Missing/absent nutrients, zeros, distinct units, and independent activity facts.
SELECT pg_temp.require(
  (SELECT foods = 3 AND foods_with_amount = 2 AND amount_coverage = 2::numeric/3
     AND total_amount = 2 AND avg_amount = 1
   FROM reporting.nutrient_profile WHERE nutrient_name = 'Fiber' AND nutrient_unit = 'G')
  AND (SELECT foods = 3 AND foods_with_amount = 1 AND avg_amount = 2000
       FROM reporting.nutrient_profile WHERE nutrient_name = 'Fiber' AND nutrient_unit = 'MG')
  AND (SELECT foods_with_nutrient_row = 1 AND foods_with_amount = 0 AND avg_amount IS NULL AND total_amount IS NULL
       FROM reporting.nutrient_profile WHERE nutrient_name = 'Energy')
  AND (SELECT date_key = 20250101 AND nutrient_name IS NULL
       FROM reporting.food_snapshot WHERE fdc_id = 12),
  'Nutrition null, zero, unit, missing-food coverage or snapshot date');
SELECT pg_temp.require(
  (SELECT sum(total_steps) FROM reporting.activity_profile) = (SELECT sum(total_steps) FROM first_activity)
  AND (SELECT sum(days_with_sleep) FROM reporting.activity_profile) = 1
  AND (SELECT total_minutes_asleep IS NULL AND avg_bpm IS NULL FROM reporting.fitbit_day WHERE date_key = 20240105)
  AND (SELECT total_minutes_asleep = 420 AND source_period = 'period2'
              AND sleep_source_period = 'period1' FROM reporting.fitbit_day WHERE date_key = 20240103)
  AND NOT EXISTS (SELECT FROM information_schema.columns WHERE table_schema = 'reporting'
    AND table_name IN ('food_snapshot', 'nutrient_profile') AND column_name IN ('user_id', 'profile_key')),
  'Activity/sleep joins and independent populations');

-- Incremental weight events arrive out of order. An overlapping activity day changes in raw.
INSERT INTO stage.fitbit_weight_log_raw
  (batch_id,run_id,source_period,source_file,content_hash,id,date,weight_kg,bmi,is_manual_report,log_id)
VALUES (2,'warehouse-late','period2','weight.csv','w2','u','1/2/2024 1:00:00 PM','78','24','true','late');
INSERT INTO stage.fitbit_daily_activity_raw
  (batch_id,run_id,source_period,source_file,content_hash,id,activity_date,total_steps,total_distance,
   very_active_minutes,fairly_active_minutes,lightly_active_minutes,sedentary_minutes,calories)
VALUES (2,'warehouse-late','period2','activity.csv','a2','u','1/3/2024','9000','3','0','0','30','900','231');
INSERT INTO etl.food_response_documents VALUES
  ('mongo-b',2,'request',1,200,'Revised category','{"foods":[
    {"fdcId":10,"description":"Revised name","foodNutrients":[{"nutrientName":"Fiber","unitName":"G","value":5}]}]}',
    '2025-01-02 01:00Z');
-- load: J05 2
-- load: J07 2
-- load: J09 2
-- load: J10 2
-- load: J09 2
-- load: J10 2

SELECT pg_temp.require(
  (SELECT count(*) = 3 AND count(*) FILTER (WHERE is_current) = 1
   FROM dwh.dim_user_profile_scd WHERE batch_id = 2 AND user_id = 'u')
  AND (SELECT valid_to = '2024-01-02 13:00Z' FROM dwh.dim_user_profile_scd
       WHERE batch_id = 2 AND user_id = 'u' AND weight_kg = 70)
  AND NOT EXISTS (
    SELECT FROM dwh.dim_user_profile_scd a JOIN dwh.dim_user_profile_scd b
      ON b.batch_id = a.batch_id AND b.user_id = a.user_id AND a.valid_from < b.valid_from
    WHERE tstzrange(a.valid_from,a.valid_to) && tstzrange(b.valid_from,b.valid_to))
  AND dwh.profile_at(1, 'u', '2024-01-05 00:00Z') = dwh.profile_at(2, 'u', '2024-01-05 00:00Z')
  AND dwh.profile_at(1, 'u', '2024-01-03 00:00Z') <> dwh.profile_at(2, 'u', '2024-01-03 00:00Z')
  AND (SELECT f.total_steps = 9000 AND p.weight_kg = 78
       FROM dwh.fact_daily_activity f JOIN dwh.dim_user_profile_scd p USING (batch_id, user_id, profile_key)
       WHERE f.batch_id = 2 AND f.date_key = 20240103),
  'Late SCD2 split, point-in-time fact lookup and stable surviving keys');
SELECT pg_temp.require(
  (SELECT count(*) = 4 FROM dwh.fact_daily_activity WHERE batch_id = 2)
  AND (SELECT snapshot_raw_count = 4 AND snapshot_dwh_count = 4 AND raw_count = 1
       FROM etl.etl_reconciliation WHERE batch_id = 2 AND source_name = 'fitbit/daily_activity')
  AND (SELECT total_steps = 10000 AND batch_id = 1 FROM reporting.fitbit_day WHERE date_key = 20240103)
  AND (SELECT description = 'First name' FROM reporting.food_snapshot
       WHERE fdc_id = 10 AND nutrient_name = 'Fiber' AND nutrient_unit = 'G'),
  'Running candidate cannot alter the published snapshot');
SELECT pg_temp.require(
  (SELECT count(DISTINCT food_key) = 2 AND count(DISTINCT batch_id) = 2
   FROM dwh.fact_food_snapshot JOIN dwh.dim_food USING (food_key) WHERE fdc_id = 10 AND nutrient_unit = 'G'),
  'Same request hash and FDC ID must retain food descriptions from both snapshots');

-- A valid stage row without either a raw winner or a reject is a mismatch, not a duplicate.
INSERT INTO stage.gym_workout_raw
  (batch_id,run_id,source_file,content_hash,age,gender,weight_kg,height_m,max_bpm,avg_bpm,resting_bpm,
   session_duration_hours,calories_burned,workout_type,experience_level,bmi)
VALUES (3,'warehouse-failed','gym.csv','unprocessed','31','Male','80','1.8','180','130','60','1','455','Cardio','2','25');
-- load: J09 3
-- load: J10 3
BEGIN;
SELECT pg_temp.require((SELECT unaccounted_count = 1 AND excluded_count = 0 AND status = 'mismatch'
  FROM etl.etl_reconciliation WHERE batch_id = 3 AND source_name = 'gym'), 'Unprocessed stage row was not flagged');
UPDATE etl.etl_batch SET status = 'failed' WHERE batch_id = 3;
UPDATE etl.etl_batch SET status = 'succeeded', published = true, finished_at = now() WHERE batch_id = 2;
SELECT pg_temp.require(
  (SELECT batch_id = 2 FROM reporting.published_batch)
  AND (SELECT batch_id = 2 AND gym_workouts = 2 AND fitbit_activity_days = 4 AND usda_foods = 1
       AND model_runs = 0 FROM reporting.kpi)
  AND (SELECT bool_and(batch_id = 2) FROM reporting.fitbit_profile)
  AND (SELECT description = 'Revised name' AND nutrient_amount = 5 FROM reporting.food_snapshot)
  AND (SELECT status = 'failed' AND NOT is_current_publication FROM reporting.etl_run WHERE batch_id = 3),
  'Report scope after publication switch, including the operations exception');
DO $$
BEGIN
  BEGIN
    PERFORM etl.lock_dwh_batch(1);
    RAISE EXCEPTION 'Published batch was writable by J09/J10';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'Warehouse loads require an unpublished running batch%' THEN RAISE; END IF;
  END;
END;
$$;

-- FP-036: Verify effective privileges as the reporting role, including actual denied writes.
SET ROLE fitpulse_reporting;
DO $$
DECLARE
  target text;
BEGIN
  PERFORM * FROM reporting.kpi;
  PERFORM * FROM reporting.workout;
  PERFORM * FROM reporting.fitbit_day;
  PERFORM * FROM reporting.fitbit_sleep;
  PERFORM * FROM reporting.fitbit_heart_rate;
  PERFORM * FROM reporting.fitbit_weight;
  PERFORM * FROM reporting.fitbit_profile;
  PERFORM * FROM reporting.activity_profile;
  PERFORM * FROM reporting.food_snapshot;
  PERFORM * FROM reporting.nutrient_profile;
  PERFORM * FROM reporting.model_run;
  PERFORM * FROM reporting.etl_run;
  PERFORM * FROM reporting.etl_reconciliation;
  PERFORM * FROM reporting.etl_log;
  PERFORM * FROM reporting.etl_watermark;
  PERFORM * FROM reporting.etl_api_audit;
  FOREACH target IN ARRAY ARRAY[
    'SELECT * FROM raw.gym_workout', 'SELECT * FROM stage.gym_workout_raw',
    'UPDATE dwh.fact_workout SET age = 20', 'DELETE FROM etl.etl_reconciliation',
    'UPDATE etl.etl_batch SET published = false', 'DELETE FROM reporting.etl_reconciliation',
    'CREATE TABLE reporting.should_be_denied (id integer)'
  ] LOOP
    BEGIN
      EXECUTE target;
      RAISE EXCEPTION 'Reporting role unexpectedly allowed %', target;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
  END LOOP;
END;
$$;
RESET ROLE;

DO $$
DECLARE
  evidence jsonb;
BEGIN
  SELECT jsonb_agg(jsonb_build_array(batch_id, profile_key, valid_from AT TIME ZONE 'UTC',
      valid_to AT TIME ZONE 'UTC', weight_kg, is_current) ORDER BY batch_id, valid_from)
  INTO evidence FROM dwh.dim_user_profile_scd WHERE user_id = 'u';
  RAISE NOTICE 'SCD2 batch/key/from UTC/to UTC/kg/current %', evidence;

  SELECT jsonb_agg(jsonb_build_array(batch_id, date_key, profile_key, total_steps) ORDER BY batch_id, date_key)
  INTO evidence FROM dwh.fact_daily_activity WHERE user_id = 'u';
  RAISE NOTICE 'Activity batch/date/key/steps %', evidence;
END;
$$;

COMMIT;

-- Planner checks on selective requests with enough rows to make index selection meaningful.
BEGIN;
INSERT INTO etl.etl_batch (batch_id, run_id, status, published) VALUES (4, 'warehouse-plan', 'succeeded', true);
INSERT INTO dwh.fact_daily_activity
SELECT 4, 'user-' || u, date_key, 'period2', 4, 0, 0, 5000, 2, 1, 1, 1, 900, 200
FROM dwh.dim_date CROSS JOIN generate_series(1, 240) AS users(u) WHERE date_key BETWEEN 20240101 AND 20240229;
INSERT INTO raw.gym_workout (natural_key, batch_id, age_band, gender, bmi_category,
                             workout_type, experience_level, source_file)
SELECT 'plan-workout-' || i, 4, 'Unknown', 'Unknown', 'Unknown', 'Unknown', 'Unknown', 'synthetic-plan.csv'
FROM generate_series(1, 12000) AS workouts(i);
INSERT INTO dwh.fact_workout (batch_id, workout_source_key, source_batch_id, source_file,
                              date_key, segment_key, workout_type_key, exercise_key,
                              experience_level, is_statistical_outlier)
SELECT 4, natural_key, 4, source_file, 0, 0,
       CASE WHEN right(natural_key, 2) = '00' THEN 0
            ELSE (SELECT workout_type_key FROM dwh.dim_workout_type WHERE code = 'hiit') END,
       0, 'Unknown', false
FROM raw.gym_workout WHERE batch_id = 4;
ANALYZE etl.etl_batch;
ANALYZE dwh.fact_daily_activity;
ANALYZE dwh.fact_workout;
SET ROLE fitpulse_reporting;
DO $$
DECLARE
  plan jsonb;
BEGIN
  EXECUTE $query$EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
    SELECT user_id, total_steps FROM reporting.fitbit_day WHERE date_key = 20240103$query$ INTO plan;
  IF NOT jsonb_path_exists(plan, '$.** ? (@."Index Name" == "fact_activity_date_idx")') THEN
    RAISE EXCEPTION 'Expected date-filter index, plan %', plan;
  END IF;
  RAISE NOTICE 'Date filter plan rows % nodes %', plan #> '{0,Plan,Actual Rows}',
    jsonb_path_query_array(plan, '$.**."Node Type"');

  EXECUTE $query$EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
    SELECT user_id, total_steps, total_minutes_asleep FROM reporting.fitbit_day
    WHERE user_id = 'user-42' AND date_key = 20240103$query$ INTO plan;
  IF NOT jsonb_path_exists(plan, '$.** ? (@."Index Name" == "fact_daily_activity_pkey")') THEN
    RAISE EXCEPTION 'Expected user/date drill-down index, plan %', plan;
  END IF;
  RAISE NOTICE 'User/day drill-down plan rows % nodes %', plan #> '{0,Plan,Actual Rows}',
    jsonb_path_query_array(plan, '$.**."Node Type"');

  EXECUTE $query$EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
    SELECT workout_source_key FROM reporting.workout WHERE workout_type_key = 0$query$ INTO plan;
  IF NOT jsonb_path_exists(plan, '$.** ? (@."Index Name" == "fact_workout_type_segment_idx")') THEN
    RAISE EXCEPTION 'Expected workout type filter index, plan %', plan;
  END IF;
  RAISE NOTICE 'Workout type filter plan rows % nodes %', plan #> '{0,Plan,Actual Rows}',
    jsonb_path_query_array(plan, '$.**."Node Type"');
END;
$$;
RESET ROLE;
ROLLBACK;

SELECT pg_temp.require((SELECT batch_id = 2 FROM reporting.published_batch),
  'Rolling back planner fixtures changed publication');
DO $$ BEGIN RAISE NOTICE 'Warehouse acceptance passed'; END $$;
