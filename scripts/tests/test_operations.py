"""Exercise J90, PostgreSQL, MongoDB and Grafana on a disposable Compose project."""
import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

from test_dashboard_sql import DASHBOARDS, DEFAULT_RANGE, interpolate, target

ROOT = Path(__file__).resolve().parents[2]
ENABLED = os.environ.get("FITPULSE_TEST_OPERATIONS") == "1"
DB = [ROOT / "pdi/psql.sh", "-XqAt", "-v", "ON_ERROR_STOP=1"]
COMPOSE = ["docker", "compose", "-f", ROOT / "compose.yaml"]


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

    def check_food_request_failure(self, batch, folder):
        curl = Path(folder) / "curl"
        curl.write_text("""#!/usr/bin/env bash
key=$(cat)
if [[ "$FAKE_CURL_EXIT" == 23 ]]; then
    echo "Response write failed for $key" >&2
    exit 23
fi
while [[ "$1" != --output ]]; do shift; done
printf '%s' "$key" > "$2"
printf '503'
""")
        curl.chmod(0o700)
        key = "ci-synthetic-api-key"
        env = {**os.environ, "PATH": f"{folder}:{os.environ['PATH']}", "USDA_API_KEY": key}
        for curl_exit, diagnostic in (("0", "HTTP 503"), ("23", "Check free disk space")):
            output = self.execute(["pdi/run_food.sh", "J04", batch, "false"],
                                  env={**env, "FAKE_CURL_EXIT": curl_exit}, code=1)
            self.assertIn(diagnostic, output)
            self.assertNotIn(key, output)

    def check_backup_restore(self, batch):
        restore = "fitpulse_restore_test"
        postgres = [*COMPOSE, "exec", "-T", "postgres", "sh", "-ec"]
        with tempfile.TemporaryFile() as backup:
            subprocess.run([*postgres, 'exec pg_dump -Fc -U "$POSTGRES_USER" "$POSTGRES_DB"'],
                           cwd=ROOT, stdout=backup, check=True, timeout=60)
            self.db(f"CREATE DATABASE {restore} TEMPLATE template0;")
            try:
                backup.seek(0)
                subprocess.run([*postgres, 'exec pg_restore --exit-on-error -U "$POSTGRES_USER" -d "$1"',
                                "pg_restore", restore], cwd=ROOT, stdin=backup, check=True, timeout=60)
                restored = self.execute([*DB, "-d", restore], sql="""
SET ROLE fitpulse_grafana;
SELECT batch_id FROM reporting.published_batch;
SELECT count(*) FROM reporting.workout;
SELECT count(*) FROM reporting.ml_run;
""")
                counts = self.db("SELECT count(*) FROM reporting.workout; SELECT count(*) FROM reporting.ml_run;")
                self.assertEqual(restored, f"{batch}\n{counts}")
            finally:
                self.db(f"DROP DATABASE {restore};")

    def explain_dashboard_queries(self):
        for name, panel in (("overview", 17), ("activity", 7), ("models", 7)):
            query = interpolate(target(name, panel)["rawSql"], DASHBOARDS[name], date_range=DEFAULT_RANGE)
            plan, = json.loads(self.db(f"SET ROLE fitpulse_grafana;\n"
                                      f"EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) {query}"))
            node = plan["Plan"]
            print(f"{name}/{panel}: {node['Node Type']}, {node['Actual Rows']} rows, "
                  f"{node['Shared Hit Blocks']} shared hits, {node['Shared Read Blocks']} shared reads, "
                  f"{plan['Execution Time']} ms")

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
        first = self.execute(["./fitpulse", "etl", "--mode", "incremental", "--fixtures"])
        order = ["J90", "J01", "J02/period1", "J02/period2", "J03", "J04", "J05", "J06", "J07", "J08", "J09", "J10", "J12"]
        self.assertEqual(re.findall(r"^(J\d+(?:/period\d)?) (?:run|batch)=", first, re.MULTILINE), order)
        first_id = self.publication()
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

            fixture.write_bytes((ROOT / "data/samples/food_api_malformed.json").read_bytes())
            broken = self.execute(["./fitpulse", "etl"], env=bad_env, code=1)
            run_id, batch = re.search(r"J90 run=(\S+) batch=(\d+)", broken).groups()
            self.assertNotIn("J05 run=", broken)
            self.assertEqual(self.publication(), second_id)
            resumed = self.execute(["./fitpulse", "etl", "--resume", run_id])
            self.assertIn("J01 batch=" + batch + " resumed from checkpoint", resumed)
            self.assertEqual(self.publication(), batch)
            self.assertEqual(self.snapshot(), snapshot)
            self.check_food_request_failure(critical_id, folder)

        no_publish = self.execute(["./fitpulse", "etl", "--no-publish"])
        unpublished = re.search(r"J90 run=\S+ batch=(\d+)", no_publish)[1]
        self.assertEqual(self.db(f"SELECT status,published FROM etl.etl_batch WHERE batch_id={unpublished}"), "succeeded|f")
        self.assertEqual(self.publication(), batch)
        self.assertEqual(self.snapshot(), snapshot)
        self.assertGreater(int(self.db(f"""
SELECT count(*) FROM reporting.etl_log WHERE batch_id={batch} AND details_json->>'status'='warning'
""")), 0)

        self.execute([*COMPOSE, "stop"])
        self.execute(["./fitpulse", "up"])
        self.assertEqual(self.publication(), batch)
        self.assertEqual(self.snapshot(), snapshot)
        # A fresh J90 run needs MongoDB as well as the restarted warehouse.
        self.execute(["./fitpulse", "etl"])
        restarted_batch = self.publication()
        self.assertNotEqual(restarted_batch, batch)
        self.assertEqual(self.snapshot(), snapshot)

        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder) / "weka"
            self.execute(["./fitpulse", "ml", restarted_batch, output])
            load = ["./fitpulse", "etl", "pdi/jobs/J11_ml.kjb", f"-param:ML_OUTPUT_DIR={output}"]
            self.assertEqual(self.execute(load), self.execute(load))
            self.assertEqual(self.db(f"SELECT count(*) FROM reporting.ml_run WHERE batch_id={restarted_batch}"), "1")

        self.check_backup_restore(restarted_batch)
        if os.environ.get("FITPULSE_TEST_EVIDENCE") == "1":
            for line in demo.splitlines():
                if line.startswith(("Services healthy in ", "J90 fixture completed in ", "Demo ready in ")):
                    print(line.split(". Open ", 1)[0])
            print("Fixture replay, publish gate, malformed API recovery, HTTP 503 and response write failure passed.")
            print("Service restart, J11 reload and PostgreSQL backup/restore passed.")
            self.explain_dashboard_queries()
