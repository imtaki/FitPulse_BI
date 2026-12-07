BEGIN;
WITH pages AS (
  SELECT * FROM etl.food_response_documents
  WHERE batch_id = '${BATCH_ID}'::bigint AND http_status = 200
), nutrients AS (
  SELECT pages.*, food->>'description' AS description,
         coalesce(nullif(food->>'foodCategory',''), pages.food_category) AS category,
         etl.source_number(food->>'fdcId') AS fdc_id,
         nullif(trim(nutrient->>'nutrientName'), '') AS nutrient_name,
         upper(nullif(trim(nutrient->>'unitName'), '')) AS unit,
         etl.source_number(nutrient->>'value') AS amount,
         position
  FROM pages
  CROSS JOIN LATERAL jsonb_array_elements(
    CASE WHEN jsonb_typeof(response_json->'foods') = 'array'
         THEN response_json->'foods' ELSE '[]'::jsonb END
  ) AS foods(food)
  CROSS JOIN LATERAL jsonb_array_elements(
    CASE WHEN jsonb_typeof(food->'foodNutrients') = 'array'
         THEN food->'foodNutrients' ELSE '[]'::jsonb END
  ) WITH ORDINALITY AS items(nutrient, position)
)
INSERT INTO raw.food_nutrition (fdc_id, nutrient_name, request_hash, mongo_doc_id, food_item_hash,
                               batch_id, food_description, food_category, nutrient_unit, nutrient_amount)
SELECT DISTINCT ON (fdc_id, nutrient_name, request_hash)
  fdc_id::bigint, nutrient_name, request_hash, mongo_doc_id,
  md5(jsonb_build_array(fdc_id, nutrient_name, unit, amount)::text),
  batch_id, description, category, unit,
  CASE WHEN abs(amount) <= 99999999.9999 THEN amount END
FROM nutrients
WHERE fdc_id > 0 AND fdc_id = trunc(fdc_id) AND nutrient_name IS NOT NULL AND description IS NOT NULL
ORDER BY fdc_id, nutrient_name, request_hash, position, unit, amount
ON CONFLICT (fdc_id, nutrient_name, request_hash) DO UPDATE
SET mongo_doc_id = EXCLUDED.mongo_doc_id, food_item_hash = EXCLUDED.food_item_hash,
    food_description = EXCLUDED.food_description, food_category = EXCLUDED.food_category,
    nutrient_unit = EXCLUDED.nutrient_unit, nutrient_amount = EXCLUDED.nutrient_amount;
COMMIT;
