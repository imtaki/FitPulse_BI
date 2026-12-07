"""Validate a source CSV against its committed fixture and print its hash and count."""
import csv
import hashlib
import sys
from pathlib import Path


def main():
    source, fixture = map(Path, sys.argv[1:])
    with fixture.open(encoding="utf-8-sig", newline="") as stream:
        expected = next(csv.reader(stream))
    with source.open(encoding="utf-8-sig", newline="") as stream:
        rows = csv.reader(stream, strict=True)
        if next(rows, None) != expected:
            raise ValueError(f"{source}: expected header {expected!r}")
        count = 0
        for row in rows:
            if len(row) != len(expected):
                raise ValueError(f"{source}:{rows.line_num}: expected {len(expected)} fields")
            count += 1
    with source.open("rb") as stream:
        print(hashlib.file_digest(stream, "sha256").hexdigest(), count)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, csv.Error) as error:
        sys.exit(str(error))
