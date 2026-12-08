import csv
import hashlib
import json
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class SourcesAndFixturesTests(unittest.TestCase):
    def test_acquisition_dry_run_validates_all_csv_fixtures(self):
        result = subprocess.run([str(ROOT / "scripts/acquire_sources.sh")], cwd=ROOT, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Offline fixture schemas and JSON cases passed", result.stdout)

    def test_food_api_fixtures_have_two_pages_and_malformed_case(self):
        page1 = json.loads((ROOT / "data/samples/food_api_page1.json").read_text())
        page2 = json.loads((ROOT / "data/samples/food_api_page2.json").read_text())
        self.assertEqual([page1["currentPage"], page2["currentPage"]], [1, 2])
        self.assertIsNone(page2["foods"][0]["foodNutrients"][-1].get("value"))
        with self.assertRaises(json.JSONDecodeError):
            json.loads((ROOT / "data/samples/food_api_malformed.json").read_text())

    def test_fixture_csv_files_parse_and_include_negative_cases(self):
        with (ROOT / "data/samples/gym_members_exercise.csv").open(newline="") as handle:
            gym = list(csv.DictReader(handle))
        self.assertTrue(any(row["Calories_Burned"].startswith("-") for row in gym))
        self.assertTrue(any(not row["Gender"] for row in gym))
        self.assertEqual(gym[0], gym[-1])
        with (ROOT / "data/samples/exercise_catalog.csv").open(newline="") as handle:
            exercise = list(csv.DictReader(handle))
        self.assertTrue(any(not row["Title"] for row in exercise))
        self.assertEqual(len(exercise), 4)

    def test_raw_sources_are_ignored_and_not_required_by_ci(self):
        ignored = subprocess.run(["git", "check-ignore", "data/raw/source.csv"], cwd=ROOT, text=True, capture_output=True)
        self.assertEqual(ignored.returncode, 0, ignored.stdout + ignored.stderr)

    def test_managed_copy_matches_source_line_endings(self):
        script = """
          stage_tables=(example)
          stage_files=("$1")
          stage_hashes=(hash)
          stage_period=period1
          batch=1
          run_id=run
          mock_psql() {
            if [[ "$*" == *pg_attribute* ]]; then
              printf value
            else
              cat
            fi
          }
          record_stage() { :; }
          psql_run=(mock_psql)
          source pdi/copy_stage.sh
        """
        with tempfile.TemporaryDirectory() as temp:
            source = Path(temp) / "input.csv"
            for ending in (b"\n", b"\r\n"):
                for final_newline in (False, True):
                    with self.subTest(ending=ending, final_newline=final_newline):
                        data = b"value" + ending + b"example"
                        source.write_bytes(data + (ending if final_newline else b""))
                        result = subprocess.run(
                            ["bash", "-e", "-c", script, "--", str(source)], cwd=ROOT, capture_output=True, check=True
                        )
                        self.assertIn(data + ending + b"\\." + ending + b"DELETE", result.stdout)

    def test_acquired_source_manifest_records_hash_and_header(self):
        with tempfile.TemporaryDirectory() as temp:
            source = Path(temp) / "gym.csv"
            source.write_text("Age,Gender\n25,Female\n")
            result = subprocess.run(["python3", str(ROOT / "scripts/record_source_manifest.py"), temp], text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            entry = json.loads((Path(temp) / "source-manifest.json").read_text())[0]
            self.assertEqual(entry["sha256"], hashlib.sha256(source.read_bytes()).hexdigest())
            self.assertEqual(entry["header"], ["Age", "Gender"])

    def test_pdi_xml_artifacts_are_well_formed_and_no_inline_secrets(self):
        xml_files = list((ROOT / "pdi").rglob("*.kjb")) + list((ROOT / "pdi").rglob("*.ktr"))
        self.assertGreaterEqual(len(xml_files), 10)
        for path in xml_files:
            ET.parse(path)
            content = path.read_text(encoding="utf-8")
            self.assertNotIn("change-me-for-local-use", content)
            self.assertNotIn("USDA_API_KEY=", content)


if __name__ == "__main__":
    unittest.main()
