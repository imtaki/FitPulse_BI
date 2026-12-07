BEGIN;
SELECT pg_advisory_xact_lock(hashtext('food_raw'), hashtext('${BATCH_ID}'));
DELETE FROM raw.food_nutrition WHERE batch_id = '${BATCH_ID}'::bigint;
DELETE FROM raw.food_snapshot_item WHERE batch_id = '${BATCH_ID}'::bigint;
WITH pages AS (
  SELECT * FROM etl.food_response_documents
  WHERE batch_id = '${BATCH_ID}'::bigint AND http_status = 200
), parsed AS (
  SELECT pages.*, food, food_position,
         nullif(btrim(food->>'description'), '') AS description,
         coalesce(nullif(btrim(food->>'foodCategory'), ''),
                  nullif(btrim(pages.food_category), ''), 'Unknown') AS category,
         etl.source_number(food->>'fdcId') AS fdc_id
  FROM pages
  CROSS JOIN LATERAL jsonb_array_elements(
    CASE WHEN jsonb_typeof(response_json->'foods') = 'array'
         THEN response_json->'foods' ELSE '[]'::jsonb END
  ) WITH ORDINALITY AS foods(food, food_position)
), foods AS (
  SELECT DISTINCT ON (request_hash, fdc_id) *
  FROM parsed
  WHERE fdc_id BETWEEN 1 AND 9223372036854775807 AND fdc_id = trunc(fdc_id)
  ORDER BY request_hash, fdc_id, food_position
), items AS (
  INSERT INTO raw.food_snapshot_item
  SELECT batch_id, request_hash, fdc_id::bigint, mongo_doc_id,
         coalesce(description, 'Unknown'), category, fetched_at
  FROM foods
), nutrients AS (
  SELECT foods.*, nullif(btrim(nutrient->>'nutrientName'), '') AS nutrient_name,
         upper(nullif(btrim(nutrient->>'unitName'), '')) AS unit,
         etl.source_number(nutrient->>'value') AS amount,
         position
  FROM foods
  CROSS JOIN LATERAL jsonb_array_elements(
    CASE WHEN jsonb_typeof(food->'foodNutrients') = 'array'
         THEN food->'foodNutrients' ELSE '[]'::jsonb END
  ) WITH ORDINALITY AS entries(nutrient, position)
)
INSERT INTO raw.food_nutrition (fdc_id, nutrient_name, request_hash, mongo_doc_id, food_item_hash,
                               batch_id, food_description, food_category, nutrient_unit, nutrient_amount)
SELECT DISTINCT ON (fdc_id, nutrient_name, request_hash, unit)
  fdc_id::bigint, nutrient_name, request_hash, mongo_doc_id,
  md5(jsonb_build_array(fdc_id, nutrient_name, unit, amount)::text),
  batch_id, coalesce(description, 'Unknown'), category, unit,
  CASE WHEN abs(amount) <= 99999999.9999 THEN amount END
FROM nutrients
WHERE nutrient_name IS NOT NULL
ORDER BY fdc_id, nutrient_name, request_hash, unit, position;
COMMIT;
