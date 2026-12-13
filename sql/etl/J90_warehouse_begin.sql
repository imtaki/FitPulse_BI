DO $warehouse$
DECLARE
  master_batch bigint := '${BATCH_ID}'::bigint;
  quality_passed boolean;
  publish_batch boolean;
  gate_logs jsonb;
  gate_counts jsonb;
  gym_rejects jsonb;
  other_rejects jsonb;
BEGIN
  BEGIN
