BEGIN;
WITH parsed AS (
 SELECT s.*,lower(regexp_replace(btrim(title),'[[:space:]]+',' ','g')) normalized_title,
   CASE WHEN nullif(btrim(rating),'') ~ '^[0-9]+([.][0-9]+)?$' THEN rating::numeric END rating_n
 FROM stage.exercise_catalog_raw s WHERE batch_id='${BATCH_ID}'::bigint
), rejected AS (
 INSERT INTO raw.fitbit_reject(batch_id,entity_name,stage_id,reason_code,raw_payload)
 SELECT batch_id,'exercise_catalog',stage_id,'BLANK_TITLE',to_jsonb(p) FROM parsed p
 WHERE nullif(normalized_title,'') IS NULL ON CONFLICT(batch_id,entity_name,stage_id) DO NOTHING RETURNING 1
), chosen AS (
 SELECT DISTINCT ON(normalized_title) * FROM parsed WHERE normalized_title<>''
 ORDER BY normalized_title,source_row_id,stage_id
)
INSERT INTO raw.exercise_catalog(exercise_key,batch_id,title_canonical,title_raw,source_row_id,exercise_type,body_part,equipment,difficulty,rating)
SELECT regexp_replace(normalized_title,' ','_','g'),batch_id,initcap(normalized_title),title,coalesce(nullif(source_row_id,''),stage_id::text),coalesce(nullif(btrim(type),''),'Unknown'),coalesce(nullif(btrim(body_part),''),'Unknown'),coalesce(nullif(btrim(equipment),''),'Unknown'),coalesce(nullif(btrim(level),''),'Unknown'),rating_n FROM chosen
ON CONFLICT(exercise_key) DO NOTHING;

DELETE FROM etl.etl_reconciliation WHERE batch_id = '${BATCH_ID}'::bigint
  AND source_name = 'exercise';
INSERT INTO etl.etl_reconciliation (batch_id, source_name, stage_count, raw_count, reject_count, status)
SELECT batch.id, 'exercise', counts.staged, counts.loaded, counts.rejected,
       CASE WHEN counts.staged = counts.loaded + counts.rejected THEN 'matched' ELSE 'warning' END
FROM (SELECT '${BATCH_ID}'::bigint AS id) AS batch
CROSS JOIN LATERAL (
  SELECT (SELECT count(*) FROM stage.exercise_catalog_raw WHERE batch_id = batch.id) AS staged,
         (SELECT count(*) FROM raw.exercise_catalog WHERE batch_id = batch.id) AS loaded,
         (SELECT count(*) FROM raw.fitbit_reject WHERE batch_id = batch.id AND entity_name = 'exercise_catalog') AS rejected
) AS counts;

COMMIT;
