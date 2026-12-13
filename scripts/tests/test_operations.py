"""Exercise J90, PostgreSQL, MongoDB and Grafana on a disposable Compose project."""
import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ENABLED = os.environ.get("FITPULSE_TEST_OPERATIONS") == "1"
DB = [ROOT / "pdi/psql.sh", "-XqAt", "-v", "ON_ERROR_STOP=1"]


@unittest.skipUnless(ENABLED, "Requires a disposable FitPulse Compose project")
class OperationsTests(unittest.TestCase):
    def execute(self, command, *, env=None, sql=None, code=0):
        result = subprocess.run(command, cwd=ROOT, env=env, input=sql, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
        self.assertEqual(result.returncode, code, result.stdout)
        return result.stdout.strip()

    def db(self, statement):
        return self.execute(DB, sql=statement)

    def publication(self):
        return self.db("SELECT batch_id FROM reporting.published_batch")

    def snapshot(self):
        statement = """
WITH rows AS (
  SELECT 'workout' AS entity, to_jsonb(w) - '{batch_id,source_batch_id}'::text[] AS data FROM reporting.workout w
  UNION ALL SELECT 'daily', to_jsonb(w) - '{batch_id,source_batch_id}'::text[] FROM reporting.fitbit_day w
  UNION ALL SELECT 'sleep', to_jsonb(w) - '{batch_id,source_batch_id}'::text[] FROM reporting.fitbit_sleep w
  UNION ALL SELECT 'pulse', to_jsonb(w) - '{batch_id,source_batch_id}'::text[] FROM reporting.fitbit_heart_rate w
  UNION ALL SELECT 'weight', to_jsonb(w) - '{batch_id,source_batch_id}'::text[] FROM reporting.fitbit_weight w
  UNION ALL SELECT 'food', to_jsonb(w) - '{batch_id,mongo_doc_id,request_hash,fetched_at,date_key,snapshot_date}'::text[]
    FROM reporting.food_snapshot w
  UNION ALL SELECT 'watermark', to_jsonb(w) FROM etl.etl_watermark w
  UNION ALL SELECT 'date', to_jsonb(d) FROM dwh.dim_date d
  UNION ALL SELECT 'segment', to_jsonb(d) FROM dwh.dim_demographic_segment d
  UNION ALL SELECT 'type', to_jsonb(d) FROM dwh.dim_workout_type d
  UNION ALL SELECT 'exercise', to_jsonb(d) FROM dwh.dim_exercise d
  UNION ALL SELECT 'food_dim', to_jsonb(d) FROM dwh.dim_food d
  UNION ALL SELECT 'profile', to_jsonb(d) FROM dwh.user_profile_version d
  UNION ALL SELECT 'profile_intervals', to_jsonb(d) - '{batch_id,source_batch_id}'::text[] FROM reporting.fitbit_profile d
  UNION ALL SELECT 'model', to_jsonb(d) FROM dwh.dim_model d
  UNION ALL SELECT 'model_run', to_jsonb(d) FROM reporting.model_run d
)
SELECT entity, count(*), encode(sha256(convert_to(string_agg(data::text, chr(30) ORDER BY data::text), 'UTF8')), 'hex') FROM rows GROUP BY entity ORDER BY entity;
"""
        records = (line.split("|", 2) for line in self.db(statement).splitlines())
        return {entity: (int(count), digest) for entity, count, digest in records}

    def test_fp040_through_fp043(self):
        demo = self.execute(["./fitpulse", "demo"])
        self.assertIn("Demo ready", demo)
        self.execute(["./fitpulse", "etl", "--mode", "incremental", "--fixtures"])
        first_id = self.publication()
        steps = self.db(f"""SELECT coalesce(nullif(transformation_name,''),job_name)
            FROM etl.etl_log WHERE batch_id={first_id} AND message='Completed' ORDER BY log_id""")
        self.assertEqual(steps.splitlines(), ['J01','J02/period1','J02/period2','J03','J04','J05',
                                              'J06','J07','J08','J09','J10'])
        snapshot = self.snapshot()
        self.assertIn('0 3 * * *', self.execute(["./fitpulse", "cron", "--dry-run"]))
        self.execute(["./fitpulse", "cron"])
        second_id = self.publication()
        self.assertNotEqual(first_id, second_id)
        self.assertEqual(snapshot, self.snapshot())
        self.assertEqual(self.db(f"SELECT summary_json->>'trigger' FROM etl.etl_batch WHERE batch_id={second_id}"), "cron")
        self.assertEqual(self.db(f"""
SELECT count(*) FROM etl.etl_log WHERE batch_id={second_id} AND job_name='J02'
  AND details_json->>'SOURCE_PERIOD' IN ('period1','period2')
"""), "2")
        self.assertEqual(self.db(f"""
SELECT count(*) FROM reporting.etl_log WHERE batch_id={second_id} AND message='source_to_stage'
  AND details_json->>'source'='usda' AND details_json->>'status'='pass'
"""), "2")
        traces = self.db((ROOT / "sql/quality/lineage.sql").read_text()).splitlines()
        self.assertEqual(len(traces), 3)
        self.assertTrue(all(row.startswith(second_id + "|") for row in traces))

        with subprocess.Popen(DB, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as lock:
            lock.stdin.write("SELECT pg_advisory_lock(46621, 90); SELECT 'locked';\n")
            lock.stdin.flush()
            self.assertEqual(lock.stdout.readline().strip(), "")
            self.assertEqual(lock.stdout.readline().strip(), "locked")
            try:
                blocked = self.execute(["./fitpulse", "etl"], code=1)
                self.assertIn("could not acquire the database lock", blocked)
            finally:
                lock.stdin.close()
        self.assertEqual(self.publication(), second_id)

        self.db("""
CREATE FUNCTION etl.ops_test_drop_fact() RETURNS trigger LANGUAGE plpgsql AS
$$BEGIN RETURN NULL; END$$;
CREATE TRIGGER ops_test_drop_fact BEFORE INSERT ON dwh.fact_daily_activity
FOR EACH ROW EXECUTE FUNCTION etl.ops_test_drop_fact();
""")
        try:
            mismatch = self.execute(["./fitpulse", "etl"], code=1)
            mismatch_id = re.search(r"J90 run=\S+ batch=(\d+)", mismatch)[1]
            self.assertEqual(self.db(f"""
SELECT details_json->>'status' FROM reporting.etl_log WHERE batch_id={mismatch_id}
  AND message='reconciliation' AND details_json->>'source'='fitbit/daily_activity'
"""), "fail")
            self.assertEqual(self.publication(), second_id)
            self.assertEqual(self.snapshot(), snapshot)
        finally:
            self.db("""
DROP TRIGGER ops_test_drop_fact ON dwh.fact_daily_activity;
DROP FUNCTION etl.ops_test_drop_fact();
""")

        with tempfile.TemporaryDirectory() as folder:
            fixture = Path(folder) / "food_api_page1.json"
            fixture.write_text(json.dumps({"foods": [], "currentPage": 1, "totalPages": 0}))
            bad_env = {**os.environ, "FOOD_FIXTURE_DIR": folder}
            critical = self.execute(["./fitpulse", "etl"], env=bad_env, code=1)
            critical_id = re.search(r"J90 run=\S+ batch=(\d+)", critical)[1]
            self.assertEqual(self.db(f"SELECT status,published FROM etl.etl_batch WHERE batch_id={critical_id}"), "failed|f")
            self.assertEqual(self.db(f"""
SELECT details_json->>'status' FROM reporting.etl_log
WHERE batch_id={critical_id} AND job_name='J12' AND message='required_api'
"""), "fail")
            self.assertEqual(self.db(f"SELECT count(*) FROM dwh.fact_workout WHERE batch_id={critical_id}"), "0")
            self.assertGreater(int(self.db(f"""
SELECT count(*) FROM raw.gym_workout_reject WHERE batch_id={critical_id}
""")), 0)
            self.assertEqual(self.publication(), second_id)
            self.assertEqual(self.snapshot(), snapshot)

            fixture.write_text('{"foods":')
            broken = self.execute(["./fitpulse", "etl"], env=bad_env, code=1)
            run_id, batch = re.search(r"J90 run=(\S+) batch=(\d+)", broken).groups()
            self.assertEqual(self.db(f"SELECT count(*) FROM etl.etl_log WHERE batch_id={batch} AND job_name='J05' AND message='Completed'"), "0")
            self.assertEqual(self.publication(), second_id)
            resumed = self.execute(["./fitpulse", "etl", "--resume", run_id])
            self.assertIn("J01 batch=" + batch + " resumed from checkpoint", resumed)
            self.assertEqual(self.publication(), batch)
            self.assertEqual(self.snapshot(), snapshot)

        no_publish = self.execute(["./fitpulse", "etl", "--no-publish"])
        unpublished = re.search(r"J90 run=\S+ batch=(\d+)", no_publish)[1]
        self.assertEqual(self.db(f"SELECT status,published FROM etl.etl_batch WHERE batch_id={unpublished}"), "succeeded|f")
        self.assertEqual(self.publication(), batch)
        self.assertEqual(self.snapshot(), snapshot)
        self.assertGreater(int(self.db(f"""
SELECT count(*) FROM reporting.etl_log WHERE batch_id={batch} AND details_json->>'status'='warning'
""")), 0)
        if os.environ.get("FITPULSE_TEST_EVIDENCE") == "1":
            print(f"\n{demo}\nIncremental publications {first_id} and {second_id}: {snapshot}\n"
                  f"Reconciliation mismatch in batch {mismatch_id}.\n"
                  f"Critical batch {critical_id} kept publication {second_id}.\n"
                  f"{broken}\n{resumed}\nNo-publish batch {unpublished} kept publication {batch}.\n"
                  + "\n".join(traces))
