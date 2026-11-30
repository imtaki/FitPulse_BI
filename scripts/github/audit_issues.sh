#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

[[ $# -eq 0 ]] || fp_die "Usage: audit_issues.sh"
fp_require_github
fp_require_repository
fp_validate_manifest
repository="$(fp_repo)"
issues_file="$(mktemp -t fitpulse-audit.XXXXXX)"
trap 'rm -f "$issues_file"' EXIT
fp_fetch_issues "$repository" "$issues_file"
errors=0
open_count=0
closed_count=0

while IFS=$'\t' read -r key title milestone labels dependencies; do
  marker="<!-- fitpulse:issue-key=$key -->"
  count="$(jq -r --arg marker "$marker" '[.[] | select(.body | contains($marker))] | length' "$issues_file")"
  if (( count == 0 )); then
    printf 'ERROR: %s is missing from GitHub.\n' "$key" >&2
    errors=$((errors + 1))
    continue
  fi
  if (( count > 1 )); then
    printf 'ERROR: %s has %s duplicate markers.\n' "$key" "$count" >&2
    errors=$((errors + 1))
    continue
  fi
  number="$(fp_issue_number "$issues_file" "$key")"
  state="$(fp_issue_state "$issues_file" "$key")"
  if [[ "$state" == "CLOSED" ]]; then
    closed_count=$((closed_count + 1))
  else
    open_count=$((open_count + 1))
  fi

  actual_title="$(jq -r --arg marker "$marker" '.[] | select(.body | contains($marker)) | .title' "$issues_file")"
  [[ "$actual_title" == "$title" ]] || printf 'WARNING: %s title differs from the manifest: %s\n' "$key" "$actual_title"

  IFS=',' read -ra expected_labels <<<"$labels"
  for label in "${expected_labels[@]}"; do
    found="$(jq -r --arg marker "$marker" --arg label "$label" '.[] | select(.body | contains($marker)) | [.labels[].name] | index($label) // empty' "$issues_file")"
    if [[ -z "$found" ]]; then
      printf 'ERROR: %s (#%s) is missing label %s.\n' "$key" "$number" "$label" >&2
      errors=$((errors + 1))
    fi
  done
  actual_milestone="$(jq -r --arg marker "$marker" '.[] | select(.body | contains($marker)) | .milestone.title // empty' "$issues_file")"
  if [[ "$actual_milestone" != "$milestone" ]]; then
    printf 'ERROR: %s (#%s) has milestone %s instead of %s.\n' "$key" "$number" "${actual_milestone:-none}" "$milestone" >&2
    errors=$((errors + 1))
  fi

  for dependency in $dependencies; do
    dependency_state="$(fp_issue_state "$issues_file" "$dependency")"
    if [[ "$state" == "CLOSED" && "$dependency_state" != "CLOSED" ]]; then
      printf 'ERROR: %s is closed while dependency %s is not closed.\n' "$key" "$dependency" >&2
      errors=$((errors + 1))
    elif [[ "$state" == "OPEN" && "$dependency_state" != "CLOSED" ]]; then
      printf 'BLOCKED: %s waits for %s.\n' "$key" "$dependency"
    fi
  done

  if [[ "$state" == "CLOSED" ]]; then
    completion_count="$(gh issue view "$number" --repo "$repository" --json comments | jq '[.comments[] | select(.body | contains("<!-- fitpulse:completion -->"))] | length')"
    if (( completion_count == 0 )); then
      printf 'ERROR: %s (#%s) is closed without a completion PR/evidence comment.\n' "$key" "$number" >&2
      errors=$((errors + 1))
    fi
  fi
done < <(jq -r '.issues[] | [.id, .title, .milestone, (.labels | join(",")), (.depends_on | join(" "))] | @tsv' "$FP_MANIFEST")

printf 'Audit summary: %s open, %s closed, %s error(s).\n' "$open_count" "$closed_count" "$errors"
(( errors == 0 ))
