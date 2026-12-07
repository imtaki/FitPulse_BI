-- This script runs inside the J90 warehouse transaction.
DELETE FROM etl.etl_reconciliation WHERE batch_id = '${BATCH_ID}'::bigint
  AND source_name IN ('exercise', 'usda', 'usda/nutrients');

WITH run AS (SELECT '${BATCH_ID}'::bigint AS id),
exercise AS (
  SELECT 'exercise' AS source,
    (SELECT sum(source_rows) FROM etl.source_file WHERE batch_id = id
       AND source_name = 'exercise_catalog_raw' AND status = 'loaded') AS source_rows,
    (SELECT count(*) FROM stage.exercise_catalog_raw WHERE batch_id = id) AS staged,
    (SELECT count(*) FROM raw.exercise_catalog WHERE batch_id = id) AS kept,
    (SELECT count(*) FROM raw.fitbit_reject WHERE batch_id = id AND entity_name = 'exercise_catalog') AS rejects,
    (SELECT count(*) FROM stage.exercise_catalog_raw s WHERE s.batch_id = id
       AND NOT EXISTS (SELECT FROM raw.fitbit_reject r WHERE (r.batch_id,r.entity_name,r.stage_id) =
         (s.batch_id,'exercise_catalog',s.stage_id))
       AND NOT EXISTS (SELECT FROM raw.exercise_catalog r WHERE r.exercise_key =
         regexp_replace(lower(regexp_replace(btrim(s.title),'[[:space:]]+',' ','g')),' ','_','g'))) AS missing,
    (SELECT count(*) FROM raw.exercise_catalog WHERE batch_id <= id) AS raw_snapshot,
    (SELECT count(*) FROM dwh.dim_exercise d JOIN raw.exercise_catalog r ON r.exercise_key = d.source_key
       WHERE r.batch_id <= id) AS fact_snapshot
  FROM run
), foods AS (
  SELECT etl.source_number(food->>'fdcId') AS fdc_id, d.request_hash
  FROM run JOIN etl.food_response_documents d ON d.batch_id = id AND d.http_status = 200
  CROSS JOIN LATERAL jsonb_array_elements(d.response_json->'foods') AS food
), nutrition AS (
  SELECT 'usda',
    (SELECT sum(response_rows) FROM etl.api_audit WHERE batch_id = id AND source_name = 'usda'),
    (SELECT count(*) FROM foods),
    (SELECT count(*) FROM raw.food_snapshot_item WHERE batch_id = id),
    (SELECT count(*) FROM foods WHERE fdc_id IS NULL OR fdc_id <= 0
       OR fdc_id > 9223372036854775807 OR fdc_id <> trunc(fdc_id)),
    (SELECT count(*) FROM (SELECT DISTINCT request_hash,fdc_id FROM foods
       WHERE fdc_id BETWEEN 1 AND 9223372036854775807 AND fdc_id = trunc(fdc_id)) valid
       WHERE NOT EXISTS (SELECT FROM raw.food_snapshot_item r WHERE r.batch_id = id
         AND (r.request_hash,r.fdc_id) = (valid.request_hash,valid.fdc_id))),
    (SELECT count(*) FROM raw.food_snapshot_item WHERE batch_id = id),
    (SELECT count(DISTINCT (f.request_hash, f.food_key)) FROM dwh.fact_food_snapshot f WHERE batch_id = id)
  FROM run
), counted AS (
  SELECT * FROM exercise UNION ALL SELECT * FROM nutrition
)
INSERT INTO etl.etl_reconciliation (batch_id,source_name,source_count,stage_count,raw_count,dwh_count,reject_count,
  represented_count,excluded_count,exclusion_reason,unaccounted_count,snapshot_raw_count,snapshot_dwh_count,status)
SELECT id,source,source_rows,staged,kept,fact_snapshot,rejects,kept,greatest(staged-kept-rejects-missing,0),
       'Duplicate source keys',missing,raw_snapshot,fact_snapshot,
       CASE WHEN source_rows IS DISTINCT FROM staged OR missing > 0 OR raw_snapshot <> fact_snapshot
               OR staged < kept + rejects THEN 'mismatch'
            WHEN staged > kept + rejects THEN 'warning' ELSE 'matched' END
FROM run CROSS JOIN counted;

-- Food facts contain one row per reported nutrient, or a placeholder for a food with none.
WITH run AS (SELECT '${BATCH_ID}'::bigint AS id),
counts AS (
  SELECT id,
    (SELECT count(*) FROM raw.food_snapshot_item f
       LEFT JOIN raw.food_nutrition n USING (batch_id,request_hash,fdc_id) WHERE f.batch_id = id) AS expected,
    (SELECT count(*) FROM dwh.fact_food_snapshot WHERE batch_id = id) AS actual
  FROM run
)
INSERT INTO etl.etl_reconciliation
  (batch_id,source_name,stage_count,raw_count,dwh_count,represented_count,excluded_count,unaccounted_count,
   snapshot_raw_count,snapshot_dwh_count,status)
SELECT id,'usda/nutrients',expected,expected,actual,expected,0,0,expected,actual,
       CASE WHEN expected = actual THEN 'matched' ELSE 'mismatch' END
FROM counts;
