"""Check the SQL maintained in dashboard JSON against real reporting contracts."""
import json
import os
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DASHBOARDS = {p.stem: json.loads(p.read_text()) for p in (ROOT / "grafana/dashboards").glob("*.json")}
PGLITE = os.environ.get("PGLITE_MODULE")
RUN_ID = "1" * 64
DEFAULT_RANGE = ("2016-01-01 00:00:00Z", "2099-12-31 23:59:59Z")

RUNNER = """
import {readFileSync, readdirSync} from 'node:fs';
const {PGlite} = await import(process.env.PGLITE_MODULE);
const db = new PGlite();
const {fixture, checks} = JSON.parse(readFileSync(0,'utf8'));
try {
  const migrations = readdirSync('sql/migrations').filter(x => x.endsWith('.sql')).sort()
    .map(file => readFileSync('sql/migrations/'+file,'utf8'));
  for (const migration of migrations) await db.exec(migration);
  await db.exec(fixture);
  for (const migration of migrations) await db.exec(migration);
  const results = [];
  for (const {query, denied} of checks) {
    try {
      const result = await db.query(query);
      if (denied) throw Error('Read-only datasource statement succeeded');
      results.push(result.rows);
    } catch (error) {
      if (!denied || error.code !== '42501') throw Error(query+'\\n'+error.message);
      results.push([]);
    }
  }
  console.log(JSON.stringify(results));
} finally {
  await db.close();
}
"""


def fixture_sql():
    scenario = (ROOT / "sql/tests/warehouse_acceptance.sql").read_text()
    scenario = scenario.split("-- Incremental weight events", 1)[0]

    def include(match):
        job, batch = match.groups()
        path, = (ROOT / "sql/etl").glob(f"{job}_*.sql")
        return path.read_text().replace("${BATCH_ID}", batch)

    return re.sub(r"^-- load: (J\d+) (\d+)$", include, scenario, flags=re.MULTILINE) + (
        ROOT / "sql/tests/dashboard_fixture.sql"
    ).read_text()


def quote(value):
    return "'" + str(value).replace("'", "''") + "'"


def interpolate(raw, dashboard, values=None, date_range=None):
    """Match Grafana's sqlstring quoting and raw custom All expansion."""
    defaults = {v["name"]: v.get("current", {}).get("value", "") for v in dashboard["templating"]["list"]}
    defaults.update(values or {})

    def format_values(match):
        value = defaults[match[1]]
        choices = value if isinstance(value, list) else [value]
        return ",".join(quote("__all__" if item == "$__all" else item) for item in choices)

    result = re.sub(r"\$\{(\w+):sqlstring\}", format_values, raw)
    if date_range:
        start, end = map(quote, date_range)
        result = re.sub(r"\$__timeFilter\(([^)]+)\)", rf"\1 BETWEEN {start} AND {end}", result)
        result = result.replace("$__timeFrom()", start).replace("$__timeTo()", end)
    return result


def target(name, panel_id):
    return next(p["targets"][0] for p in DASHBOARDS[name]["panels"] if p["id"] == panel_id)


class DashboardContracts(unittest.TestCase):
    def test_provisioned_dashboards_and_navigation(self):
        self.assertEqual(set(DASHBOARDS), {"overview", "workouts", "activity", "body", "nutrition", "models", "operations"})
        for name, dashboard in DASHBOARDS.items():
            with self.subTest(dashboard=name):
                self.assertEqual(dashboard["uid"], "fitpulse-" + name)
                self.assertEqual(dashboard["timezone"], "utc")
                self.assertTrue(dashboard["links"][0]["keepTime"] and dashboard["links"][0]["includeVars"])
                ids = {p["id"] for p in dashboard["panels"]}
                self.assertEqual(len(ids), len(dashboard["panels"]))
                declared = {v["name"] for v in dashboard["templating"]["list"]}
                for variable in dashboard["templating"]["list"]:
                    if variable.get("includeAll"):
                        self.assertEqual(variable["allValue"], "'__all__'")
                        self.assertEqual(variable["current"]["value"], "$__all")
                saved = json.dumps(dashboard)
                self.assertFalse(re.search(r"password|secureJsonData|api[_-]?key", saved, re.I))
                self.assertFalse(re.search(r"\b(raw|stage|dwh|etl)\.[a-z_]", saved, re.I))
                self.assertLessEqual(set(re.findall(r"\$\{(\w+):sqlstring\}", saved)), declared)
                for url in re.findall(r'(/d/fitpulse-[a-z]+\?[^"]*(?:\\\"[^"]*\\\"[^"]*)*)', saved):
                    destination = DASHBOARDS[re.match(r"/d/fitpulse-([a-z]+)", url)[1]]
                    self.assertIn("from=${__from}&to=${__to}", url)
                    self.assertLessEqual(set(re.findall(r"(?:var-|\$\{)(\w+)(?:=|:queryparam)", url)),
                                         {v["name"] for v in destination["templating"]["list"]})
                    panel = re.search(r"viewPanel=panel-(\d+)", url)
                    if panel:
                        self.assertIn(int(panel[1]), {p["id"] for p in destination["panels"]})
        self.assertIn("fitpulse_grafana", (ROOT / "grafana/provisioning/datasources/postgres.yaml").read_text())
        self.assertIn("folderUid: fitpulse-bi", (ROOT / "grafana/provisioning/dashboards/fitpulse.yaml").read_text())
        self.assertIn("GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH: /etc/fitpulse/dashboards/overview.json",
                      (ROOT / "compose.yaml").read_text())

    @unittest.skipUnless(PGLITE, "Requires the isolated PGlite SQL integration runner")
    def test_fp061_through_fp067_reporting(self):
        cases = []
        checks = []

        def enqueue(statement, denied=False):
            index = len(checks)
            checks.append({"query": statement, "denied": denied})
            return index

        def verify(name, index, expect):
            cases.append((name, index, expect))

        def report(name, panel, values=None, date_range=DEFAULT_RANGE):
            return enqueue(interpolate(target(name, panel)["rawSql"], DASHBOARDS[name], values, date_range))

        kpi = enqueue("SELECT to_jsonb(k) AS kpi FROM reporting.kpi k")
        workout_total = enqueue(
            """SELECT sum(w.calories_burned) AS kcal FROM dwh.fact_workout w
               JOIN dwh.dim_demographic_segment d USING(segment_key) WHERE d.gender='Female'""")
        workout_key = enqueue("SELECT workout_source_key AS id FROM dwh.fact_workout WHERE age=28")
        fitbit_total = enqueue("SELECT sum(total_steps) AS steps FROM dwh.fact_daily_activity WHERE user_id='u'")
        fact_bpm = enqueue("SELECT avg_bpm FROM dwh.fact_daily_heart_rate WHERE user_id='u' AND date_key=20240103")
        fact_weight = enqueue("SELECT count(*) AS logs FROM dwh.fact_weight_log WHERE user_id='u'")
        ml_metric = enqueue("SELECT value FROM dwh.ml_metric WHERE registered_run_id LIKE '%/linear-1' AND partition='test' AND metric='rmse'")
        class_predictions = enqueue("SELECT count(*) AS observations FROM dwh.ml_prediction WHERE registered_run_id LIKE '%/j48-1' AND partition='test'")
        run_seconds = enqueue("SELECT extract(epoch FROM finished_at-started_at) AS duration FROM etl.etl_batch WHERE batch_id=3")
        enqueue("SET ROLE fitpulse_reporting")
        enqueue("DELETE FROM reporting.etl_watermark WHERE false", denied=True)
        enqueue("SELECT * FROM raw.gym_workout", denied=True)

        # Verify every panel and dropdown under realistic All, single, multi, and empty values.
        for name, dashboard in DASHBOARDS.items():
            variable_values = {v["name"]: v.get("current", {}).get("value", "")
                               for v in dashboard["templating"]["list"]}
            if name == "models":
                variable_values["model_run"] = RUN_ID
            for variable in dashboard["templating"]["list"]:
                if variable["type"] == "query":
                    enqueue(interpolate(variable["query"], dashboard, variable_values, DEFAULT_RANGE))
            for panel in dashboard["panels"]:
                if "targets" not in panel:
                    continue
                report(name, panel["id"], variable_values)
                multi = {v["name"]: ["O'Brien", "__absent__"] for v in dashboard["templating"]["list"] if v.get("multi")}
                report(name, panel["id"], variable_values | multi)
                report(name, panel["id"], variable_values | {v: [] for v in multi})

        for panel in DASHBOARDS["overview"]["panels"]:
            if panel["type"] == "stat":
                column, = re.findall(r"SELECT (\w+) FROM reporting.kpi", panel["targets"][0]["rawSql"])
                verify("overview " + column, report("overview", panel["id"]), lambda result, all_rows, c=column:
                       self.assertEqual(float(result[0][c]), float(all_rows[kpi][0]["kpi"][c])))
        verify("published batch", report("overview", 2), lambda r, _: self.assertEqual(r[0]["batch_id"], 1))
        verify("latest ETL state", report("overview", 3), lambda r, _: self.assertEqual((r[0]["batch_id"], r[0]["status"]), (3, "failed")))
        verify("latest ML status", report("overview", 16), lambda r, _: self.assertEqual(r[0]["status"], "Kiértékelt"))

        verify("workout fact total", report("workouts", 2, {"gender": "Female"}), lambda r, all_rows:
               self.assertEqual(sum(float(row["total_kcal"]) for row in r), float(all_rows[workout_total][0]["kcal"])))
        verify("workout order and source key", report("workouts", 4, {"gender": ["Female", "Unknown"]}), lambda r, result:
               self.assertEqual([(row["workout_source_key"] == result[workout_key][0]["id"], row["gender"]) for row in r],
                                [(True, "Female"), (False, "Unknown")]))
        verify("undated can be excluded", report("workouts", 4, {"undated":"Nem"}), lambda r, _: self.assertEqual(r, []))

        verify("activity aggregation", report("activity", 2, {"user_id": "u"}), lambda r, all_rows:
               self.assertEqual((r[0]["steps"], r[0]["sleep_days"]), (all_rows[fitbit_total][0]["steps"], 1)))
        verify("cross-period and missing sleep", report("activity", 8, {"activity_key": "75/20240103"}), lambda r, all_rows:
               self.assertEqual([(row["minutes_asleep"], row["sleep_source_period"], row["same_period_bpm"]) for row in r],
                                [(None, "period1", all_rows[fact_bpm][0]["avg_bpm"])]))
        verify("matched sleep", report("activity", 8, {"activity_key": "75/20240104"}), lambda r, _:
               self.assertEqual([row["minutes_asleep"] for row in r], [390]))

        for end, weight, bmi in (("2024-01-03 12:00Z", 70, "Normal"), ("2024-01-05 00:00Z", 82, "Overweight")):
            verify("SCD2 as of " + end, report("body", 4, {"user_id":"u"}, ("2024-01-01 00:00Z", end)), lambda r, _, w=weight,b=bmi:
                   self.assertEqual([(float(row["weight_kg"]),row["bmi_category"],row["height_m"]) for row in r], [(w,b,None)]))
        detailed_weights = report("body", 6, {"user_id":"u"})
        verify("weight grain", detailed_weights, lambda r, all_rows: self.assertEqual(len(r), all_rows[fact_weight][0]["logs"]))
        verify("BMI boundaries", enqueue("SELECT bmi_category, count(*) AS categories FROM reporting.fitbit_weight GROUP BY bmi_category"),
               lambda r, _: self.assertIn("Unknown", {row["bmi_category"] for row in r}))

        verify("nutrition units and coverage", report("nutrition", 2, {"nutrient":["Fiber [G]", "Fiber [MG]", "Energy [KCAL]"]}),
               lambda r,_: self.assertEqual({row["nutrient_unit"]: (row["foods"], row["foods_with_value"],
                    None if row["avg_amount"] is None else float(row["avg_amount"])) for row in r},
                    {"G":(3,2,1.0),"MG":(3,1,2000.0),"KCAL":(3,0,None)}))
        verify("explicit zero", report("nutrition", 3, {"nutrient":"Fiber [G]"}), lambda r,_:
               self.assertIn(("Reported zero",0), [(row["description"],float(row["nutrient_amount"])) for row in r]))

        model = {"model_run":RUN_ID, "model":"linear-1", "partition":"test"}
        verify("Weka metric", report("models", 2, model), lambda r,all_rows:
               self.assertEqual([(row["partition"],row["value"]) for row in r if row["metric"] == "rmse"],
                                [("test",all_rows[ml_metric][0]["value"])]))
        for partition, residual, bucket in (("test", -5, "-10–0 kcal"), ("train_cv", 5, "0–10 kcal")):
            filters = model | {"partition":partition}
            verify(f"{partition} residual", report("models", 6, filters), lambda r,_,v=residual:
                   self.assertEqual([row["residual"] for row in r], [v]))
            verify(f"{partition} residual counts", report("models", 4, filters), lambda r,_,b=bucket:
                   self.assertEqual(r, [{"kcal_range":b,"observations":1}]))
        def verify_confusion(matrix, all_rows):
            self.assertEqual({row["partition"] for row in matrix}, {"test"})
            self.assertEqual(sum(row[level] for row in matrix for level in ("Beginner","Intermediate","Advanced")),
                             all_rows[class_predictions][0]["observations"])
            self.assertEqual({row["actual_class"]: row["Intermediate"] for row in matrix},
                             {"Advanced":0,"Beginner":0,"Intermediate":1})

        verify("confusion matrix", report("models", 5, {"model_run":RUN_ID,"model":"j48-1","partition":"test"}), verify_confusion)
        verify("anomaly context", report("models", 7, {"model_run":RUN_ID}), lambda r,_:
               self.assertEqual({(row["population"],row["reason"],row["source_batch_id"]) for row in r},
                                {("workout","AVG_BPM_IQR",1),("heart_rate","AVG_BPM_IQR",1)}))
        verify("ML source drill-down", report("models", 8, {"model_run":RUN_ID,"observation":"heart_rate/75/20240103"}),
               lambda r,_: self.assertEqual([(row["population"],row["source_key"],row["source"]) for row in r],
                                             [("Fitbit","u","period2")]))

        verify("run duration", report("operations", 3, {"batch":"3"}), lambda r,all_rows:
               self.assertEqual(float(r[0]["duration_seconds"]), float(all_rows[run_seconds][0]["duration"])))
        verify("induced critical failure", report("operations", 4, {"batch":"3","severity":"critical","dq_status":"fail"}),
               lambda r,_: self.assertIn(("warehouse-failed","required_facts","0","3"),
                    [(row["run_id"],row["message"],row["expected"],row["actual"]) for row in r]))
        verify("API failure", report("operations", 8, {"batch":"3"}), lambda r,_:
               self.assertEqual([(row["http_status"],row["page_number"]) for row in r], [(500,2)]))

        result = subprocess.run(["node","--input-type=module","-e",RUNNER], cwd=ROOT, text=True, capture_output=True,
                                input=json.dumps({"fixture":fixture_sql(),"checks":checks}), timeout=90)
        self.assertEqual(result.returncode,0,result.stderr)
        results = json.loads(result.stdout)
        for label,index,expect in cases:
            with self.subTest(check=label):
                expect(results[index],results)
