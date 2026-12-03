#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

[[ $# -ge 3 ]] || fp_die "Usage: complete_issue.sh FP-XXX --pr URL [--evidence PATH_OR_URL] [--apply]"
key="$1"
shift
pr_url=""
evidence=""
apply_args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pr)
      [[ $# -ge 2 ]] || fp_die "--pr requires a URL."
      pr_url="$2"
      shift 2
      ;;
    --evidence)
      [[ $# -ge 2 ]] || fp_die "--evidence requires a path or URL."
      evidence="$2"
      shift 2
      ;;
    --apply|--dry-run)
      apply_args+=("$1")
      shift
      ;;
    *) fp_die "Unknown argument: $1" ;;
  esac
done
if (( ${#apply_args[@]} > 0 )); then
  fp_parse_apply "${apply_args[@]}"
else
  fp_parse_apply
fi
[[ "$key" =~ ^FP-[0-9]{3}$ ]] || fp_die "Invalid issue key: $key"
[[ "$pr_url" =~ ^https://github\.com/[^/]+/[^/]+/pull/[0-9]+$ ]] || fp_die "--pr must be a GitHub pull request URL."
if [[ -n "$evidence" ]]; then
  if [[ "$evidence" =~ ^https:// ]]; then
    :
  else
    [[ "$evidence" != /* && "$evidence" != *".."* ]] || fp_die "Evidence path must be relative and stay inside the repository."
    [[ -f "$FP_ROOT/$evidence" ]] || fp_die "Evidence file does not exist: $evidence"
  fi
fi
jq -e --arg key "$key" '.issues[] | select(.id == $key)' "$FP_MANIFEST" >/dev/null || fp_die "Unknown issue key: $key"

comment="<!-- fitpulse:completion -->"$'\n\n'"A munkafázis lezárási hivatkozásai:"$'\n\n'"- PR: $pr_url"
if [[ -n "$evidence" ]]; then
  comment+=$'\n'"- Bizonyíték: $evidence"
fi
if (( FP_APPLY == 0 )); then
  if [[ -n "$evidence" ]]; then
    printf '[dry-run] Would comment on and close %s with PR %s and evidence %s.\n' "$key" "$pr_url" "$evidence"
  else
    printf '[dry-run] Would comment on and close %s with PR %s.\n' "$key" "$pr_url"
  fi
  exit 0
fi

fp_require_github
fp_require_repository
repository="$(fp_repo)"
issues_file="$(mktemp -t fitpulse-complete.XXXXXX)"
trap 'rm -f "$issues_file"' EXIT
fp_fetch_issues "$repository" "$issues_file"
number="$(fp_issue_number "$issues_file" "$key")"
[[ -n "$number" ]] || fp_die "GitHub issue not found for $key."
[[ "$(fp_issue_state "$issues_file" "$key")" == "OPEN" ]] || fp_die "$key is not open; refusing to change its state."
gh issue close "$number" --repo "$repository" --comment "$comment" >/dev/null
printf 'Closed %s (#%s) with PR and evidence references.\n' "$key" "$number"
