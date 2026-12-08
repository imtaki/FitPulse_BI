#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# != 1 || ! -d "$1" ]]; then
  echo 'Usage: run_ml_load.sh <Weka output directory>' >&2
  exit 2
fi
snapshot="$(mktemp -d)"
trap 'rm -rf "$snapshot"' EXIT
(
  cd -- "$1"
  source "$root/ml/artifacts.sh"
  for file in SHA256SUMS "${artifacts[@]}"; do
    [[ -f "$file" ]] || { echo "J11: missing $file" >&2; exit 1; }
    cp -- "$file" "$snapshot/"
  done
)
cd "$snapshot"
source "$root/ml/artifacts.sh"
shasum -a 256 "${artifacts[@]}" > actual.sha256
cmp -s SHA256SUMS actual.sha256 || { echo 'J11: artifact checksum mismatch' >&2; exit 1; }

stream_table() {
  local name="$1" file="$2"
  # A psql COPY terminator must never be accepted from the input file.
  printf '%s\n' "\\copy ml_stage_${name} FROM stdin WITH (FORMAT csv, DELIMITER E'\\t', QUOTE E'\\x01', HEADER MATCH)"
  cat "$file"
  printf '\\.\n'
}

for spec in 'run.tsv 11' 'models.tsv 5' 'predictions.tsv 7' 'metrics.tsv 7' 'anomalies.tsv 8'; do
  read -r file fields <<< "$spec"
  LC_ALL=C awk -F '\t' -v fields="$fields" '
    NF != fields || /[\001\r]/ { exit 1 }
    END { if (!NR) exit 1 }
  ' "$file" && [[ "$(tail -c 1 "$file" | od -An -tu1 | tr -d ' ')" == 10 ]] ||
    { echo "J11: malformed TSV file $file" >&2; exit 1; }
done

{
  cat "$root/sql/etl/J11_ml_stage.sql"
  stream_table run run.tsv
  stream_table models models.tsv
  stream_table predictions predictions.tsv
  stream_table metrics metrics.tsv
  stream_table anomalies anomalies.tsv
  cat "$root/sql/etl/J11_ml_publish.sql"
} | "$root/pdi/psql.sh" -Xq -v ON_ERROR_STOP=1 \
    -v "artifact_hash=$(shasum -a 256 SHA256SUMS | cut -d ' ' -f 1)" \
    -v "source_hash=$(shasum -a 256 source.tsv | cut -d ' ' -f 1)" \
    -v "regression_hash=$(shasum -a 256 regression-train.arff | cut -d ' ' -f 1)" \
    -v "classification_hash=$(shasum -a 256 classification-train.arff | cut -d ' ' -f 1)"
