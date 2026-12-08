-- FP-020..FP-028: source registry and Mongo raw response mirror for SQL flattening
CREATE TABLE IF NOT EXISTS etl.source_file (
 source_file_id BIGSERIAL PRIMARY KEY,batch_id BIGINT NOT NULL REFERENCES etl.etl_batch(batch_id) ON DELETE CASCADE,
 run_id TEXT NOT NULL,source_name TEXT NOT NULL,source_period TEXT NOT NULL DEFAULT '',source_path TEXT NOT NULL,
 content_hash TEXT NOT NULL,source_rows BIGINT NOT NULL DEFAULT 0,staged_rows BIGINT NOT NULL DEFAULT 0,
 rejected_rows BIGINT NOT NULL DEFAULT 0,status TEXT NOT NULL CHECK(status IN('loaded','failed')),
 error_message TEXT,loaded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),UNIQUE(batch_id,source_name,source_period,source_path,content_hash));
CREATE TABLE IF NOT EXISTS etl.food_response_documents (
 mongo_doc_id TEXT PRIMARY KEY,batch_id BIGINT NOT NULL REFERENCES etl.etl_batch(batch_id) ON DELETE CASCADE,
 request_hash TEXT NOT NULL,page_number INTEGER NOT NULL CHECK(page_number>0),http_status INTEGER NOT NULL,
 food_category TEXT NOT NULL,response_json JSONB NOT NULL,fetched_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
 UNIQUE(batch_id,request_hash,page_number));
CREATE OR REPLACE FUNCTION etl.fitbit_timestamp(value text) RETURNS timestamp
LANGUAGE plpgsql IMMUTABLE STRICT AS $$
DECLARE
  input text := trim(value);
  parts text[];
  hour integer;
BEGIN
  IF input !~* '^[0-9]{1,2}/[0-9]{1,2}/[0-9]{4}( [0-9]{1,2}:[0-9]{2}:[0-9]{2} (AM|PM))?$' THEN
    RETURN NULL;
  END IF;
  parts := string_to_array(translate(input, '/:', '  '), ' ');
  hour := coalesce(parts[4]::int, 12);
  IF hour NOT BETWEEN 1 AND 12 OR parts[5]::int > 59 OR parts[6]::int > 59 THEN
    RETURN NULL;
  END IF;
  RETURN make_timestamp(parts[3]::int, parts[1]::int, parts[2]::int,
    hour % 12 + CASE WHEN upper(parts[7]) = 'PM' THEN 12 ELSE 0 END,
    coalesce(parts[5]::int, 0), coalesce(parts[6]::int, 0));
EXCEPTION WHEN datetime_field_overflow THEN
  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION etl.source_number(value text) RETURNS numeric
LANGUAGE sql IMMUTABLE STRICT AS $$
  -- Fitbit exports floating-point measurements with up to 17 fractional digits.
  SELECT CASE WHEN trim(value) ~ '^[+-]?[0-9]{1,12}([.][0-9]{1,17})?$'
              THEN trim(value)::numeric END
$$;

CREATE OR REPLACE FUNCTION etl.source_integer(value text) RETURNS integer
LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT CASE WHEN trim(value) ~ '^[+-]?[0-9]{1,10}$' THEN
    CASE WHEN trim(value)::bigint BETWEEN -2147483648 AND 2147483647
         THEN trim(value)::integer END
  END
$$;
