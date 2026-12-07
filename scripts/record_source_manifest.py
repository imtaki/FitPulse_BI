#!/usr/bin/env python3
"""Record source CSV hashes and headers before ingestion."""
from __future__ import annotations
import csv
import hashlib
import json
import sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else 'data/raw').resolve()
if not root.is_dir():
    raise SystemExit(f'Source directory not found: {root}')
records = []
for path in sorted(root.rglob('*.csv')):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    with path.open(newline='', encoding='utf-8-sig') as stream:
        header = next(csv.reader(stream), [])
    records.append({'path': str(path.relative_to(root)), 'sha256': digest.hexdigest(), 'header': header})
if not records:
    raise SystemExit(f'No CSV sources found under {root}')
out = root / 'source-manifest.json'
out.write_text(json.dumps(records, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
print(f'Recorded {len(records)} source CSV hashes and headers in {out}')
