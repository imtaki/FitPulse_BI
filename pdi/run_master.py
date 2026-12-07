"""J90, shared by manual, demo and cron runs."""
import argparse
import json
import os
import re
import subprocess
import sys
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PSQL = [ROOT / "pdi/psql.sh", "-XqAt", "-v", "ON_ERROR_STOP=1"]
SOURCES = (
    ("J01", None), ("J02", "period1"), ("J02", "period2"), ("J03", None),
    ("J04", None), ("J05", None),
)
WAREHOUSE = ("J06", "J07", "J08", "J09", "J10", "J12")


def sql(statement, **variables):
    command = PSQL.copy()
    for name, value in variables.items():
        command.extend(("-v", f"{name}={value}"))
    result = subprocess.run(command, input=statement + "\n", text=True, stdout=subprocess.PIPE, check=True)
    return result.stdout.strip()


def load_warehouse(batch, publish):
    statements = ["BEGIN;", "SAVEPOINT warehouse;"]
    for job in WAREHOUSE:
        path, = (ROOT / "sql/etl").glob(f"{job}_*.sql")
        source = path.read_text().removeprefix("BEGIN;\n").rstrip().removesuffix("COMMIT;")
        statements.extend((f"\\echo {job} batch={batch}", source.replace("${BATCH_ID}", batch)))
        if job != "J12":
            statements.append(f"""
INSERT INTO etl.etl_log (batch_id,job_name,level,message)
VALUES ({batch},'{job}','INFO','Completed');
""")
    statements.append((ROOT / "sql/etl/J90_finish.sql").read_text())
    try:
        output = sql("\n".join(statements), batch=batch, publish=int(publish))
    except subprocess.CalledProcessError as error:
        print(error.stdout, end="", flush=True)
        raise
    print(output, flush=True)
    return output.splitlines()[-1] == "succeeded"


def run(args, settings):
    run_id = args.resume or str(uuid.uuid4())
    params = json.dumps(settings)
    if args.resume:
        batch = sql("""
UPDATE etl.etl_batch SET status='running',finished_at=NULL
WHERE run_id=:'run' AND status IN ('failed','running') AND NOT published
  AND summary_json - 'trigger' = :'params'::jsonb - 'trigger'
  AND batch_id = (SELECT max(batch_id) FROM etl.etl_batch)
RETURNING batch_id;
""", run=run_id, params=params)
        if not batch:
            raise RuntimeError("Resume requires the latest failed or interrupted run and its original parameters.")
    else:
        batch = sql("""
INSERT INTO etl.etl_batch (run_id,status,summary_json)
SELECT :'run','running',:'params'::jsonb
WHERE NOT EXISTS (
  SELECT FROM etl.etl_batch WHERE published AND summary_json ? 'fixtures'
    AND summary_json->'fixtures' <> :'params'::jsonb->'fixtures'
)
RETURNING batch_id;
""", run=run_id, params=params)
        if not batch:
            raise RuntimeError("Fixture and full publications require separate warehouse databases.")
    print(f"J90 run={run_id} batch={batch} {params}", flush=True)

    step = "J90"
    try:
        completed = set(sql("""
SELECT coalesce(transformation_name, job_name) FROM etl.etl_log
WHERE batch_id=:batch AND job_name IN ('J01','J02','J03','J04','J05')
  AND message='Completed';
""", batch=batch).splitlines())
        for job, period in SOURCES:
            step = f"{job}/{period}" if period else job
            if step in completed:
                print(f"{step} batch={batch} resumed from checkpoint", flush=True)
                continue
            path, = (ROOT / "pdi/jobs").glob(f"{job}_*.kjb")
            options = {"BATCH_ID": batch, "USE_FIXTURES": str(settings["fixtures"]).lower()}
            if period:
                options["SOURCE_PERIOD"] = period
            if job in ("J04", "J05"):
                options.update(FOOD_CATEGORY=args.food_category, API_MAX_PAGES=str(args.api_max_pages))
            print(f"{step} run={run_id} {json.dumps(options)}", flush=True)
            subprocess.run(
                [ROOT / "pdi/run_kitchen.sh", path, *(f"-param:{k}={v}" for k, v in options.items())],
                check=True, env={**os.environ, "FITPULSE_RUN_ID": run_id, "FITPULSE_MANAGED": "1"},
            )
            sql("""
INSERT INTO etl.etl_log (batch_id,job_name,transformation_name,level,message,details_json)
VALUES (:batch,:'job',:'step','INFO','Completed',:'options'::jsonb);
""", batch=batch, job=job, step=step, options=json.dumps(options))
        step = "J06–J12"
        return 0 if load_warehouse(batch, args.publish) else 1
    except (OSError, RuntimeError, subprocess.CalledProcessError, KeyboardInterrupt) as error:
        print(f"J90 failed at {step} for run {run_id}, batch {batch}: {error}", file=sys.stderr)
        sql("""
UPDATE etl.etl_batch SET status='failed',finished_at=clock_timestamp()
WHERE batch_id=:batch AND status='running';
INSERT INTO etl.etl_log (batch_id,job_name,transformation_name,level,message)
VALUES (:batch,'J90',:'step','ERROR','Child job failed. See operator output.');
""", batch=batch, step=step)
        return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", choices=("fixture", "full", "incremental", "ml-reload"), default="fixture")
    parser.add_argument("--fixtures", action="store_true", help="Use fixture inputs in incremental mode")
    parser.add_argument("--no-publish", dest="publish", action="store_false")
    parser.add_argument("--resume", metavar="RUN_ID")
    parser.add_argument("--food-category", default="Fruits")
    parser.add_argument("--api-max-pages", type=int, choices=range(1, 100), metavar="1–99", default=2)
    parser.add_argument("--trigger", choices=("manual", "demo", "cron"), default="manual")
    args = parser.parse_args()
    if args.fixtures and args.mode != "incremental":
        parser.error("--fixtures is for incremental mode")
    if args.mode == "ml-reload":
        parser.error("ML reload requires the J11 loader from FP-054.")
    if not re.fullmatch(r"[\w -]{1,80}", args.food_category):
        parser.error("Use a food category of 1–80 letters, numbers, spaces or hyphens.")
    settings = dict(mode=args.mode, fixtures=args.fixtures or args.mode == "fixture",
                    publish=args.publish, food_category=args.food_category,
                    api_max_pages=args.api_max_pages, trigger=args.trigger)
    # Hold a database session lock across child processes and the publication transaction.
    with subprocess.Popen(PSQL, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as lock:
        try:
            lock.stdin.write("SELECT pg_try_advisory_lock(46621, 90);\n")
            lock.stdin.flush()
            if lock.stdout.readline().strip() != "t":
                raise RuntimeError("J90 could not acquire the database lock. Check PostgreSQL health or retry after the active run.")
            return run(args, settings)
        finally:
            lock.stdin.close()


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(f"J90: {error}")
