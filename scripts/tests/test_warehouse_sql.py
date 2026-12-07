"""Run the warehouse acceptance scenario on a disposable migrated database."""
import os
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PGLITE = os.environ.get('PGLITE_MODULE')
NATIVE = os.environ.get('FITPULSE_TEST_POSTGRES') == '1'
RUNNER = """
import {readFileSync, readdirSync} from 'node:fs';
const {PGlite} = await import(process.env.PGLITE_MODULE);
const db = new PGlite();
try {
    for (const file of readdirSync('sql/migrations').filter(name => name.endsWith('.sql')).sort()) {
        await db.exec(readFileSync('sql/migrations/' + file, 'utf8'));
    }
    await db.exec(readFileSync(0, 'utf8'), {onNotice: notice => console.log(notice.message)});
} catch (error) {
    console.error(error.message, error.where || '', error.detail || '');
    process.exitCode = 1;
} finally {
    await db.close();
}
"""


@unittest.skipUnless(PGLITE or NATIVE, 'Requires PGlite or the disposable PostgreSQL integration database')
class WarehouseSqlTests(unittest.TestCase):
    def test_fp030_through_fp036_acceptance(self):
        def include_load(match):
            job_id, batch_id = match.groups()
            path, = (ROOT / 'sql/etl').glob(f'{job_id}_*.sql')
            return path.read_text().replace('${BATCH_ID}', batch_id)

        scenario = (ROOT / 'sql/tests/warehouse_acceptance.sql').read_text()
        sql = re.sub(r'^-- load: (J\d+) (\d+)$', include_load, scenario, flags=re.MULTILINE)
        command = ['psql', '-X', '-v', 'ON_ERROR_STOP=1'] if NATIVE else [
            'node', '--input-type=module', '-e', RUNNER
        ]
        result = subprocess.run(command, cwd=ROOT, input=sql, text=True, capture_output=True, timeout=90)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn('Warehouse acceptance passed', output)
        if os.environ.get('FITPULSE_TEST_EVIDENCE') == '1':
            print(output)
