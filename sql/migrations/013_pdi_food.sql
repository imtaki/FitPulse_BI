BEGIN;

CREATE TABLE IF NOT EXISTS etl.food_response_attempt (
  mongo_doc_id text PRIMARY KEY,
  batch_id bigint NOT NULL REFERENCES etl.etl_batch ON DELETE CASCADE,
  request_hash text NOT NULL,
  page_number integer NOT NULL,
  http_status integer NOT NULL,
  food_category text NOT NULL,
  response_text text,
  fetched_at timestamptz NOT NULL,
  UNIQUE (batch_id, page_number)
);

-- Kitchen reads this after copying the original document back from MongoDB.
CREATE OR REPLACE FUNCTION etl.accept_food_page(batch bigint, page integer, page_limit integer, attempt integer)
RETURNS TABLE(next_page text, next_attempt text, more text) LANGUAGE plpgsql AS $$
DECLARE
  response etl.food_response_attempt%ROWTYPE;
  body jsonb;
  food_count integer;
  total_pages numeric;
BEGIN
  SELECT * INTO STRICT response FROM etl.food_response_attempt WHERE batch_id=batch AND page_number=page;
  IF (response.http_status=429 OR response.http_status BETWEEN 500 AND 599) AND attempt<4 THEN
    PERFORM pg_sleep(attempt);
    RETURN QUERY SELECT page::text,(attempt+1)::text,'true';
    RETURN;
  END IF;
  IF response.http_status=200 AND pg_input_is_valid(response.response_text,'jsonb') THEN
    body := response.response_text::jsonb;
  END IF;
  IF jsonb_typeof(body->'foods') IS DISTINCT FROM 'array'
    OR body->>'currentPage' IS DISTINCT FROM page::text
    OR coalesce(body->>'totalPages','') !~ '^[0-9]{1,16}$' THEN
    RAISE EXCEPTION 'Food response failed validation on page % (HTTP %)', page,response.http_status;
  END IF;
  food_count := jsonb_array_length(body->'foods');
  total_pages := (body->>'totalPages')::numeric;
  INSERT INTO etl.food_response_documents
  VALUES (response.mongo_doc_id,batch,response.request_hash,page,response.http_status,response.food_category,body,response.fetched_at)
  ON CONFLICT (mongo_doc_id) DO UPDATE SET response_json=excluded.response_json,fetched_at=excluded.fetched_at;
  INSERT INTO etl.api_audit (batch_id,source_name,request_hash,http_status,page_number,response_rows,fetched_at)
  VALUES (batch,'usda',response.request_hash,response.http_status,page,food_count,response.fetched_at);
  RETURN QUERY SELECT (page+1)::text,'1',(food_count>0 AND page<least(total_pages,page_limit))::text;
END
$$;

COMMIT;
