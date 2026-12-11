"""Smoke-test file provisioned dashboards through Grafana's PostgreSQL plugin."""
import base64
import datetime
import json
import os
import unittest
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from test_dashboard_sql import DASHBOARDS, interpolate

URL = os.environ.get("FITPULSE_TEST_GRAFANA_URL")


@unittest.skipUnless(URL, "Requires a fresh provisioned Grafana instance")
class GrafanaProvisioningTests(unittest.TestCase):
    def request(self, path, body=None, expected=200):
        credential = f'{os.environ.get("GRAFANA_ADMIN_USER", "admin")}:{os.environ["GRAFANA_ADMIN_PASSWORD"]}'
        authorization = base64.b64encode(credential.encode()).decode()
        request = Request(URL + path, data=None if body is None else json.dumps(body).encode(),
                          headers={"Authorization": "Basic " + authorization, "Content-Type": "application/json"})
        try:
            response = urlopen(request, timeout=20)
        except HTTPError as error:
            response = error
        with response:
            payload = json.load(response)
            self.assertEqual(response.status, expected, payload)
            return payload

    def query(self, sources, expected=200):
        now = datetime.datetime.now(datetime.timezone.utc)
        now_ms = int(now.timestamp() * 1000)
        return self.request("/api/ds/query", {"queries": sources, "from": "1451606400000", "to": str(now_ms)}, expected)

    def test_native_provisioning_read_only_and_queries(self):
        source = self.request("/api/datasources/uid/fitpulse-postgres")
        self.assertEqual(source["user"], "fitpulse_grafana")
        self.assertTrue(source["readOnly"])
        self.assertEqual(self.request("/api/datasources/uid/fitpulse-postgres/health")["status"], "OK")
        self.assertEqual(self.request("/api/dashboards/home")["dashboard"]["uid"], "fitpulse-overview")

        for name, local in DASHBOARDS.items():
            with self.subTest(dashboard=name):
                provisioned = self.request(f"/api/dashboards/uid/fitpulse-{name}")
                self.assertTrue(provisioned["meta"]["provisioned"])
                self.assertEqual(provisioned["meta"]["folderUid"], "fitpulse-bi")
                dashboard = provisioned["dashboard"]
                self.assertEqual([panel["title"] for panel in dashboard["panels"] if "title" in panel],
                                 [panel["title"] for panel in local["panels"] if "title" in panel])
                targets = [{**target, "rawSql": interpolate(target["rawSql"], dashboard), "refId": str(panel["id"])}
                           for panel in dashboard["panels"] for target in panel.get("targets", [])]
                result = self.query(targets)["results"]
                self.assertEqual(set(result), {t["refId"] for t in targets})
                for value in result.values():
                    self.assertNotIn("error", value)

        for sql in ("DELETE FROM reporting.etl_watermark WHERE false",
                    "SELECT 1 FROM raw.gym_workout_reject LIMIT 0"):
            with self.subTest(sql=sql):
                denied = self.query([{"datasource": {"uid": "fitpulse-postgres", "type": "postgres"},
                                      "rawQuery": True, "format": "table", "refId": "A",
                                      "rawSql": sql}], expected=400)
                self.assertIn("permission denied", denied["results"]["A"]["error"].lower())
