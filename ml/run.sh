#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# != 2 ]]; then
  echo 'Usage: ml/run.sh <published-batch-id> <new-output-directory>' >&2
  exit 2
fi
: "${WEKA_CLASSPATH:?Set WEKA_CLASSPATH to Weka 3.8.6 and its runtime libraries}"
output="$2"
umask 077
mkdir "$output"
trap 'rm -rf -- "$output"' EXIT
"$root/pdi/export_ml.sh" "$1" > "$output/source.tsv"
java -Djava.awt.headless=true -Dfitpulse.ml.source="$root/ml/FitPulseML.java" -cp "$WEKA_CLASSPATH" "$root/ml/FitPulseML.java" "$output"
(
  cd "$output"
  source "$root/ml/artifacts.sh"
  shasum -a 256 "${artifacts[@]}" > SHA256SUMS
)
trap - EXIT
