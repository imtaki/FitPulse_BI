import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
class EtlContractsTests(unittest.TestCase):
 def test_fitbit_job_runs_each_entity_transformation(self):
  root=ET.parse(ROOT/'pdi/jobs/J02_fitbit_stage.kjb').getroot()
  names={entry.findtext('name') for entry in root.findall('./entries/entry')}
  for entity in ('daily_activity','sleep_day','heartrate','weight_log'): self.assertIn(f'T02_fitbit_{entity}',names)
 def test_stage_transformations_have_explicit_mapping_and_lineage(self):
  for path in (ROOT/'pdi/transformations').glob('T0[123]*.ktr'):
   root=ET.parse(path).getroot()
   self.assertTrue(any(step.findtext('type') == 'CsvInput' and step.findall('./fields/field') for step in root.findall('.//step')))
   text=path.read_text(); self.assertIn('batch_id',text); self.assertIn('content_hash',text); self.assertIn('run_id',text)
 def test_raw_jobs_have_connection_and_batch_parameter(self):
  for path in (ROOT/'pdi/jobs').glob('J0[678]*.kjb'):
   root=ET.parse(path).getroot(); self.assertTrue(root.findall('.//connection'))
   self.assertTrue(root.findall('./parameters/parameter[name="BATCH_ID"]'))
   self.assertIn(f'{path.stem.split("_")[0]}_',root.findtext('.//sqlfilename',''))
 def test_food_jobs_use_shared_capture_and_load_entrypoint(self):
  for job in ('J04_food_api_mongo', 'J05_mongo_to_raw_nutrition'):
   root = ET.parse(ROOT / f'pdi/jobs/{job}.kjb').getroot()
   shell = root.find("./entries/entry[type='SHELL']")
   self.assertIsNotNone(shell)
   self.assertTrue(shell.findtext('filename').endswith('/run_food.sh'))
  self.assertIn('FROM etl.food_response_documents', (ROOT / 'sql/etl/J05_food_to_raw.sql').read_text())
