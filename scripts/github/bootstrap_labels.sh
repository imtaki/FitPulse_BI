#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

fp_parse_apply "$@"
command -v jq >/dev/null 2>&1 || fp_die "jq is required."
[[ -f "$FP_ROOT/planning/labels.json" ]] || fp_die "planning/labels.json is missing."

repository="$(fp_repo)"
if (( FP_APPLY )); then
  fp_require_github
  fp_require_repository
fi

while IFS=$'\t' read -r name color description; do
  if (( FP_APPLY )); then
    gh label create "$name" --repo "$repository" --color "$color" --description "$description" --force >/dev/null
    printf 'Synchronized label: %s\n' "$name"
  else
    printf '[dry-run] Would create or update label %s (%s) in %s.\n' "$name" "$color" "$repository"
  fi
done < <(jq -r '.[] | [.name, .color, .description] | @tsv' "$FP_ROOT/planning/labels.json")
