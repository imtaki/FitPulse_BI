-- FP-011: Schemas and least-privilege roles (idempotent)

CREATE SCHEMA IF NOT EXISTS stage;
CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS dwh;
CREATE SCHEMA IF NOT EXISTS etl;
CREATE SCHEMA IF NOT EXISTS reporting;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'fitpulse_etl') THEN
    CREATE ROLE fitpulse_etl NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'fitpulse_reporting') THEN
    CREATE ROLE fitpulse_reporting NOLOGIN;
  END IF;
END
$$;

-- ETL role: full DML/DDL usage on stage, raw, dwh, etl
GRANT USAGE, CREATE ON SCHEMA stage, raw, dwh, etl TO fitpulse_etl;
GRANT USAGE ON SCHEMA reporting TO fitpulse_etl;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA stage, raw, dwh, etl TO fitpulse_etl;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA stage, raw, dwh, etl TO fitpulse_etl;

ALTER DEFAULT PRIVILEGES IN SCHEMA stage, raw, dwh, etl
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO fitpulse_etl;
ALTER DEFAULT PRIVILEGES IN SCHEMA stage, raw, dwh, etl
  GRANT USAGE, SELECT ON SEQUENCES TO fitpulse_etl;

-- Reporting role: strictly read-only on reporting schema
REVOKE ALL ON SCHEMA stage, raw, dwh, etl FROM fitpulse_reporting;
GRANT USAGE ON SCHEMA reporting TO fitpulse_reporting;
GRANT SELECT ON ALL TABLES IN SCHEMA reporting TO fitpulse_reporting;

ALTER DEFAULT PRIVILEGES IN SCHEMA reporting
  GRANT SELECT ON TABLES TO fitpulse_reporting;
