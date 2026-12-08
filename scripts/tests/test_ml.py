"""Acceptance tests for FP-050 through FP-054 on Weka and disposable PostgreSQL."""
import csv
import hashlib
import math
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def rows(directory, name):
    with (directory / (name + ".tsv")).open() as source:
        return list(csv.DictReader(source, delimiter="\t"))


def rehash(directory):
    manifest = directory / "SHA256SUMS"
    files = [line.split(maxsplit=1)[1] for line in manifest.read_text().splitlines()]
    manifest.write_text("".join(
        f"{hashlib.sha256((directory / name).read_bytes()).hexdigest()}  {name}\n" for name in files
    ))


@unittest.skipUnless(os.environ.get("FITPULSE_TEST_ML") == "1", "Requires Weka and a disposable migrated PostgreSQL database")
class MlAcceptanceTests(unittest.TestCase):
    def command(self, *args, sql=None, error=None):
        result = subprocess.run(args, cwd=ROOT, input=sql, text=True, capture_output=True, timeout=120)
        output = result.stdout + result.stderr
        if error is None:
            self.assertEqual(result.returncode, 0, output)
        else:
            self.assertNotEqual(result.returncode, 0, output)
            self.assertIn(error, output)
        return result.stdout.strip()

    def query(self, sql):
        return self.command("pdi/psql.sh", "-XAtq", "-v", "ON_ERROR_STOP=1", sql=sql)

    def test_fp050_through_fp054(self):
        batch = self.query("SELECT nextval(pg_get_serial_sequence('etl.etl_batch','batch_id'));")

        def warehouse_job(match):
            path, = (ROOT / "sql/etl").glob(f"{match[1]}_*.sql")
            return path.read_text().replace("${BATCH_ID}", batch)

        fixture = (ROOT / "sql/tests/ml_fixture.sql").read_text().replace(":batch", batch)
        self.query(re.sub(r"^-- load: (J\d+)$", warehouse_job, fixture, flags=re.MULTILINE))
        failed = self.query(
            f"INSERT INTO etl.etl_batch (run_id,status) VALUES ('weka-failed-{batch}','failed') RETURNING batch_id;"
        )

        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            run = temp / "first"
            rerun = temp / "second"
            self.command("./fitpulse", "ml", failed, str(temp / "unpublished"),
                         error="Expected a successfully published warehouse batch")
            self.assertFalse((temp / "unpublished").exists())
            self.command("./fitpulse", "ml", batch, str(run))
            self.command("./fitpulse", "ml", batch, str(rerun))
            self.assertEqual((run / "SHA256SUMS").read_bytes(), (rerun / "SHA256SUMS").read_bytes())
            self.check_datasets(run)
            self.check_evaluation(run)
            self.check_anomalies(run)
            self.check_reload(run, temp, batch)
            if os.environ.get("FITPULSE_TEST_EVIDENCE") == "1":
                for name in ("SHA256SUMS", "run.tsv", "distributions.tsv", "metrics.tsv", "anomalies.tsv"):
                    print(f"\n{name}\n{(run / name).read_text()}")

    def check_datasets(self, run):
        expected = ["age", "weight_kg", "height_m", "resting_bpm", "workout_type"]
        mapping = {}
        for task, target in (("regression", "calories_burned"), ("classification", "experience_level")):
            partition = [r for r in rows(run, "partitions") if r["task"] == task]
            mapping[task] = {r["source_key"]: r["partition"] for r in partition if r["partition"] != "excluded"}
            self.assertEqual(len(mapping[task]), 62)
            self.assertEqual(len([r for r in partition if r["partition"] == "excluded"]), 1)
            for name in ("train", "test"):
                source = (run / f"{task}-{name}.arff").read_text()
                self.assertEqual(re.findall(r"^@attribute (\w+)", source, re.MULTILINE), expected + [target])
                self.assertIn("@attribute workout_type {cardio,hiit,strength,yoga,unknown}", source)
                distribution = [r for r in rows(run, "distributions") if (r["task"], r["partition"]) == (task, name)]
                count = len(source.split("@data\n", 1)[1].strip().splitlines())
                self.assertEqual(count, sum(int(r["count"]) for r in distribution))
                self.assertEqual(count, sum(r["partition"] == name for r in partition))
            self.assertEqual({r["cv_fold"] for r in partition if r["partition"] == "train"}, set("12345"))
            self.assertTrue(all(not r["cv_fold"] for r in partition if r["partition"] != "train"))
        self.assertIn("?,", (run / "regression-train.arff").read_text() + (run / "regression-test.arff").read_text())
        self.assertTrue(all(mapping["regression"][key] == mapping["classification"][key]
                            for key in mapping["regression"].keys() & mapping["classification"].keys()))
        self.assertEqual((run / "activity.csv").read_text().splitlines()[1], "5000,2.000,10,20,30,900,1500")
        self.assertEqual(len(rows(run, "activity-keys")), 1)

    def check_evaluation(self, run):
        predictions = rows(run, "predictions")
        metrics = rows(run, "metrics")
        models = rows(run, "models")
        partition = {(r["task"], r["source_key"]): r["partition"] for r in rows(run, "partitions")}
        self.assertEqual({(r["task"], r["model_version"]) for r in models if r["task"] != "anomaly"}, {
            ("regression", "zero-r-1"), ("regression", "linear-1"), ("regression", "random-forest-1"),
            ("classification", "zero-r-1"), ("classification", "j48-1"),
        })
        for model in (m for m in models if m["task"] != "anomaly"):
            task, version = model["task"], model["model_version"]
            for name in ("train_cv", "test"):
                expected_keys = {key for (domain, key), split in partition.items()
                                 if domain == task and split == ("train" if name == "train_cv" else "test")}
                group = [r for r in predictions if (r["task"], r["model_version"], r["partition"]) == (task, version, name)]
                values = [r for r in metrics if (r["task"], r["model_version"], r["partition"]) == (task, version, name)]
                if name == "test" and model["selected"] != "true" and version != "zero-r-1":
                    self.assertEqual((group, values), ([], []))
                    continue
                self.assertEqual({r["source_key"] for r in group}, expected_keys)
                self.assertEqual(len(group), len(expected_keys))
                score = {r["metric"]: float(r["value"]) for r in values if not r["actual_class"]}
                self.assertEqual(score["n"], len(group))
                if task == "regression":
                    residuals = [float(r["actual"]) - float(r["predicted"]) for r in group]
                    self.assertEqual(residuals, [float(r["residual"]) for r in group])
                    self.assertAlmostEqual(score["rmse"], math.sqrt(sum(x * x for x in residuals) / len(group)))
                    self.assertAlmostEqual(score["mae"], sum(map(abs, residuals)) / len(group))
                else:
                    cells = {(r["actual_class"], r["predicted_class"]): int(float(r["value"]))
                             for r in values if r["metric"] == "confusion"}
                    self.assertEqual(len(cells), 9)
                    for (actual, predicted), count in cells.items():
                        self.assertEqual(count, sum((r["actual"], r["predicted"]) == (actual, predicted) for r in group))
                    self.assertEqual(sum(cells.values()), len(group))
                    self.assertAlmostEqual(score["accuracy"], sum(r["actual"] == r["predicted"] for r in group) / len(group))
        for task, metric, order in (("regression", "rmse", min), ("classification", "macro_f1", max)):
            selection_scores = {r["model_version"]: float(r["value"]) for r in metrics
                                if (r["task"], r["partition"], r["metric"]) == (task, "train_cv", metric)}
            selected, = [r["model_version"] for r in models if r["task"] == task and r["selected"] == "true"]
            self.assertEqual(selection_scores[selected], order(selection_scores.values()))

    def check_anomalies(self, run):
        anomalies = rows(run, "anomalies")
        self.assertEqual(len(anomalies), 6)
        signals = {(r["population"], r["reason"]): r for r in anomalies}
        self.assertEqual({key: float(value["observed"]) for key, value in signals.items()
                          if key[1] != "AVERAGE_ABOVE_PEAK"}, {
            ("workout", "MAX_BPM_OUT_OF_RANGE"): 260,
            ("workout", "LONG_WORKOUT"): 300,
            ("workout", "NONPOSITIVE_DURATION"): -2,
            ("workout", "AVG_BPM_IQR"): 205,
            ("heart_rate", "AVG_BPM_IQR"): 205,
        })
        self.assertEqual(float(signals["workout", "AVERAGE_ABOVE_PEAK"]["upper_bound"]), 110)
        self.assertTrue(all(float(r["observed"]) > float(r["upper_bound"])
                            for r in anomalies if r["reason"] in ("AVG_BPM_IQR", "AVERAGE_ABOVE_PEAK")))

    def check_reload(self, run, temp, batch):
        run_id = rows(run, "run")[0]["model_run_id"]

        def load(source, error=None):
            return self.command("./fitpulse", "etl", "pdi/jobs/J11_ml.kjb", f"-param:ML_OUTPUT_DIR={source}", error=error)

        for action, error in (
            ("checksum", "artifact checksum mismatch"),
            ("schema", "column name mismatch"),
            ("count", "file row counts differ"),
            ("prediction_key", "prediction key, target or residual failed validation"),
            ("anomaly_key", "violates foreign key constraint"),
        ):
            invalid = shutil.copytree(run, temp / action)
            if action == "schema":
                path = invalid / "metrics.tsv"
                path.write_text(path.read_text().replace("\tmetric\t", "\tinvalid_header\t", 1))
            elif action == "count":
                path = invalid / "metrics.tsv"
                path.write_text(path.read_text() + path.read_text().splitlines()[1] + "\n")
            else:
                path = invalid / ("anomalies.tsv" if action == "anomaly_key" else "predictions.tsv")
                lines = path.read_text().splitlines()
                fields = lines[1].split("\t")
                fields[2 if action == "anomaly_key" else 3] = "deadbeef" if action == "checksum" else "616273656e74"
                lines[1] = "\t".join(fields)
                path.write_text("\n".join(lines) + "\n")
            if action != "checksum":
                rehash(invalid)
            load(invalid, error)
            self.assertEqual(self.query(f"SELECT count(*) FROM dwh.ml_run WHERE batch_id = {batch};"), "0")

        with ThreadPoolExecutor(max_workers=2) as pool:
            outputs = list(pool.map(load, [run, run]))
        self.assertEqual(outputs[0], outputs[1])
        self.assertIn(run_id, outputs[0])
        self.assertEqual(outputs[0], load(run))
        changed = shutil.copytree(run, temp / "already-loaded")
        artifact = changed / "activity.csv"
        artifact.write_text(artifact.read_text().replace("5000", "5001", 1))
        rehash(changed)
        load(changed, "different artifacts already loaded for this run")
        for table, file in (("ml_prediction", "predictions"), ("ml_metric", "metrics"), ("ml_anomaly", "anomalies")):
            count = self.query(f"SET ROLE fitpulse_reporting; SELECT count(*) FROM reporting.{table} WHERE model_run_id = '{run_id}';")
            self.assertEqual(int(count), len(rows(run, file)))
        self.assertEqual(self.query(f"SELECT count(*) FROM dwh.fact_workout WHERE batch_id = {batch};"), "63")
        self.assertEqual(self.query(f"SELECT count(*) FROM dwh.fact_daily_heart_rate WHERE batch_id = {batch};"), "12")
        self.assertEqual(self.query(f"""
            SET ROLE fitpulse_reporting;
            SELECT string_agg(DISTINCT partition, ',' ORDER BY partition) FROM reporting.ml_metric
            WHERE model_run_id = '{run_id}';
            SELECT count(*) FROM reporting.ml_anomaly
            WHERE model_run_id = '{run_id}' AND reason <> '' AND source_batch_id <= {batch}
            AND (source_file = 'ml-fixture.csv' OR source_period = 'period1');
            SELECT count(*) FROM reporting.model_run
            WHERE batch_id = {batch} AND model_run_id LIKE '{run_id}/%' AND configuration ? 'task';
            """), "test,train_cv\n6\n7")
