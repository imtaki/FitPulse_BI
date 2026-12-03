-- FP-011: ETL metadata, batch control, logging, watermarks, reconciliation, and API audit

CREATE TABLE IF NOT EXISTS etl.etl_batch (
  batch_id       BIGSERIAL PRIMARY KEY,
  run_id         TEXT NOT NULL UNIQUE,
  started_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  finished_at    TIMESTAMPTZ,
  status         TEXT NOT NULL CHECK (status IN ('running', 'succeeded', 'failed')),
  published      BOOLEAN NOT NULL DEFAULT FALSE,
  summary_json   JSONB NOT NULL DEFAULT '{}'::jsonb
);

CREATE INDEX IF NOT EXISTS idx_etl_batch_status_published
  ON etl.etl_batch (status, published, started_at DESC);

CREATE TABLE IF NOT EXISTS etl.etl_log (
  log_id               BIGSERIAL PRIMARY KEY,
  batch_id             BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id) ON DELETE CASCADE,
  job_name             TEXT NOT NULL,
  transformation_name  TEXT,
  level                TEXT NOT NULL CHECK (level IN ('INFO', 'WARN', 'ERROR')),
  message              TEXT NOT NULL,
  details_json         JSONB NOT NULL DEFAULT '{}'::jsonb,
  logged_at            TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_etl_log_batch_level
  ON etl.etl_log (batch_id, level, logged_at DESC);

CREATE TABLE IF NOT EXISTS etl.etl_watermark (
  source_name      TEXT NOT NULL,
  watermark_key    TEXT NOT NULL,
  watermark_value  TEXT NOT NULL,
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  batch_id         BIGINT REFERENCES etl.etl_batch (batch_id),
  PRIMARY KEY (source_name, watermark_key)
);

CREATE TABLE IF NOT EXISTS etl.etl_reconciliation (
  recon_id      BIGSERIAL PRIMARY KEY,
  batch_id      BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id) ON DELETE CASCADE,
  source_name   TEXT NOT NULL,
  stage_count   BIGINT NOT NULL DEFAULT 0,
  raw_count     BIGINT NOT NULL DEFAULT 0,
  dwh_count     BIGINT NOT NULL DEFAULT 0,
  reject_count  BIGINT NOT NULL DEFAULT 0,
  status        TEXT NOT NULL CHECK (status IN ('matched', 'mismatch', 'warning')),
  checked_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_etl_recon_batch_source
  ON etl.etl_reconciliation (batch_id, source_name);

CREATE TABLE IF NOT EXISTS etl.api_audit (
  audit_id      BIGSERIAL PRIMARY KEY,
  batch_id      BIGINT NOT NULL REFERENCES etl.etl_batch (batch_id) ON DELETE CASCADE,
  source_name   TEXT NOT NULL,
  request_hash  TEXT NOT NULL,
  http_status   INTEGER NOT NULL,
  page_number   INTEGER NOT NULL DEFAULT 1,
  fetched_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_etl_api_audit_source_hash
  ON etl.api_audit (source_name, request_hash, page_number);
