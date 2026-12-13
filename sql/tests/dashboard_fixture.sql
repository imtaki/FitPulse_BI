-- Applied after the first published batch from warehouse_acceptance.sql.
UPDATE etl.etl_batch SET started_at = now() - interval '100 seconds', finished_at = now() - interval '40 seconds'
WHERE batch_id = 1;
UPDATE etl.etl_batch SET started_at = now() - interval '30 seconds', finished_at = now() - interval '10 seconds',
  status = 'failed' WHERE batch_id = 3;
SELECT etl.check_batch(3);
INSERT INTO etl.etl_watermark VALUES ('fixture','period1','hash-1',now(),1);
INSERT INTO etl.api_audit (batch_id,source_name,request_hash,http_status,page_number)
VALUES (3,'usda','failed-query',500,2);

-- Same-period matched controls, alongside the fixture's unmatched and cross-period observations.
INSERT INTO dwh.fact_daily_sleep
SELECT batch_id,user_id,date_key,source_period,source_batch_id,profile_key,segment_key,1,390,410
FROM dwh.fact_daily_activity WHERE batch_id=1 AND date_key=20240104;

-- Model output fixtures use the same schema populated and independently tested by J11.
UPDATE dwh.fact_workout SET experience_level='Beginner' WHERE batch_id=1 AND age=29;
INSERT INTO dwh.ml_run VALUES (repeat('1',64),1,'3.8.6',50,5,repeat('a',64),repeat('b',64),4,6,28,2,repeat('c',64));
INSERT INTO etl.etl_log (batch_id,job_name,level,message,details_json)
VALUES (1,'J11','INFO','ML artifacts loaded',jsonb_build_object('model_run_id',repeat('1',64)));
INSERT INTO dwh.model_run (batch_id,model_run_id,model_key,evaluation_run_id,selected)
SELECT 1,repeat('1',64)||'/'||task||'/'||version,
       dwh.register_model(algorithm,jsonb_build_object('task',task),repeat('a',64),50,version),
       repeat('1',64),selected
FROM (VALUES ('regression','linear-1','LinearRegression',true),('regression','zero-r-1','ZeroR',false),
             ('classification','j48-1','J48',true),('anomaly','iqr-1','InterquartileRange',false))
  AS models(task,version,algorithm,selected);

INSERT INTO dwh.ml_prediction
SELECT w.batch_id,repeat('1',64)||'/regression/'||v.version,v.partition,w.workout_source_key,
       w.calories_burned::text,v.predicted::text,w.calories_burned-v.predicted
FROM dwh.fact_workout w CROSS JOIN
     (VALUES ('linear-1','test',455),('zero-r-1','test',400),('linear-1','train_cv',395),('zero-r-1','train_cv',420))
     v(version,partition,predicted)
WHERE w.batch_id=1 AND w.age=CASE v.partition WHEN 'test' THEN 28 ELSE 29 END;
INSERT INTO dwh.ml_prediction
SELECT w.batch_id,repeat('1',64)||'/classification/j48-1',CASE w.age WHEN 28 THEN 'test' ELSE 'train_cv' END,
       w.workout_source_key,w.experience_level,'Intermediate',NULL
FROM dwh.fact_workout w WHERE w.batch_id=1;

INSERT INTO dwh.ml_metric
SELECT p.batch_id,p.registered_run_id,p.partition,'rmse',NULL,NULL,abs(p.residual)
FROM dwh.ml_prediction p WHERE p.residual IS NOT NULL
UNION ALL
SELECT batch_id,registered_run_id,partition,'n',NULL,NULL,count(*)
FROM dwh.ml_prediction GROUP BY batch_id,registered_run_id,partition
UNION ALL
SELECT p.batch_id,p.registered_run_id,p.partition,'confusion',a.label,b.label,
       ((a.label,b.label) = (p.actual,p.predicted))::int
FROM dwh.ml_prediction p
CROSS JOIN (VALUES ('Beginner'),('Intermediate'),('Advanced')) a(label)
CROSS JOIN (VALUES ('Beginner'),('Intermediate'),('Advanced')) b(label)
WHERE p.registered_run_id LIKE '%/j48-1';

INSERT INTO dwh.ml_anomaly (batch_id,registered_run_id,workout_source_key,reason,observed,lower_bound,upper_bound)
SELECT 1,repeat('1',64)||'/anomaly/iqr-1',workout_source_key,'AVG_BPM_IQR',avg_bpm,99,120
FROM dwh.fact_workout WHERE batch_id=1 AND age=28;
INSERT INTO dwh.ml_anomaly (batch_id,registered_run_id,user_id,date_key,reason,observed,lower_bound,upper_bound)
SELECT 1,repeat('1',64)||'/anomaly/iqr-1',user_id,date_key,'AVG_BPM_IQR',avg_bpm,50,70
FROM dwh.fact_daily_heart_rate WHERE batch_id=1 AND date_key=20240103;
