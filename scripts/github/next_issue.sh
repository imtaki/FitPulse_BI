#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

[[ $# -eq 0 ]] || fp_die "Usage: next_issue.sh"
fp_require_github
fp_require_repository
fp_validate_manifest
repository="$(fp_repo)"
issues_file="$(mktemp -t fitpulse-next-issue.XXXXXX)"
trap 'rm -f "$issues_file"' EXIT
fp_fetch_issues "$repository" "$issues_file"

for priority in P0 P1 P2; do
  while IFS=$'\t' read -r key title dependencies; do
    state="$(fp_issue_state "$issues_file" "$key")"
    [[ "$state" == "OPEN" ]] || continue
    ready=1
    for dependency in $dependencies; do
      if [[ "$(fp_issue_state "$issues_file" "$dependency")" != "CLOSED" ]]; then
        ready=0
        break
      fi
    done
    if (( ready )); then
      number="$(fp_issue_number "$issues_file" "$key")"
      printf '%s\t#%s\t%s\t%s\n' "$key" "$number" "$priority" "$title"
      exit 0
    fi
  done < <(jq -r --arg priority "$priority" '.issues[] | select(.priority == $priority) | [.id, .title, (.depends_on | join(" "))] | @tsv' "$FP_MANIFEST")
done

fp_die "No open issue with closed dependencies was found."
