#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

fp_parse_apply "$@"
command -v jq >/dev/null 2>&1 || fp_die "jq is required."
[[ -f "$FP_ROOT/planning/milestones.json" ]] || fp_die "planning/milestones.json is missing."

repository="$(fp_repo)"
existing=""
if (( FP_APPLY )); then
  fp_require_github
  fp_require_repository
  existing="$(mktemp -t fitpulse-milestones.XXXXXX)"
  trap 'rm -f "$existing"' EXIT
  gh api "repos/$repository/milestones?state=all&per_page=100" >"$existing"
fi

while IFS=$'\t' read -r title description; do
  if (( FP_APPLY )); then
    number="$(jq -r --arg title "$title" '[.[] | select(.title == $title)][0].number // empty' "$existing")"
    if [[ -n "$number" ]]; then
      gh api --method PATCH "repos/$repository/milestones/$number" \
        -f description="$description" >/dev/null
      printf 'Updated milestone: %s (#%s)\n' "$title" "$number"
    else
      gh api --method POST "repos/$repository/milestones" \
        -f title="$title" -f description="$description" >/dev/null
      printf 'Created milestone: %s\n' "$title"
    fi
  else
    printf '[dry-run] Would find or create milestone %s in %s.\n' "$title" "$repository"
  fi
done < <(jq -r '.[] | [.title, .description] | @tsv' "$FP_ROOT/planning/milestones.json")
