#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

fp_parse_apply "$@"
command -v jq >/dev/null 2>&1 || fp_die "jq is required."
fp_validate_manifest
repository="$(fp_repo)"

if (( FP_APPLY == 0 )); then
  while IFS=$'\t' read -r key title milestone labels dependencies; do
    printf '[dry-run] Would synchronize %s | %s | %s | dependencies: %s\n' \
      "$key" "$title" "$milestone" "${dependencies:-none}"
  done < <(jq -r '.issues[] | [.id, .title, .milestone, (.labels | join(",")), (.depends_on | join(" "))] | @tsv' "$FP_MANIFEST")
  printf '[dry-run] A second pass would replace stable dependency keys with real issue links.\n'
  exit 0
fi

fp_require_github
fp_require_repository
workdir="$(mktemp -d -t fitpulse-issues.XXXXXX)"
trap 'rm -rf "$workdir"' EXIT
fp_fetch_issues "$repository" "$workdir/issues.json"

# Refuse ambiguous identities before making any changes.
while IFS= read -r key; do
  count="$(jq -r --arg marker "<!-- fitpulse:issue-key=$key -->" '[.[] | select(.body | contains($marker))] | length' "$workdir/issues.json")"
  (( count <= 1 )) || fp_die "$key has $count matching GitHub issues. Resolve duplicates before synchronization."
done < <(jq -r '.issues[].id' "$FP_MANIFEST")

while IFS=$'\t' read -r key title milestone labels dependencies; do
  number="$(fp_issue_number "$workdir/issues.json" "$key")"
  body="$FP_ROOT/planning/issues/$(jq -r --arg key "$key" '.issues[] | select(.id == $key) | .body' "$FP_MANIFEST")"
  create_label_args=()
  edit_label_args=()
  IFS=',' read -ra label_list <<<"$labels"
  for label in "${label_list[@]}"; do
    create_label_args+=(--label "$label")
    edit_label_args+=(--add-label "$label")
  done
  if [[ -z "$number" ]]; then
    url="$(gh issue create --repo "$repository" --title "$title" --body-file "$body" \
      --milestone "$milestone" "${create_label_args[@]}")"
    printf 'Created %s: %s\n' "$key" "$url"
  else
    gh issue edit "$number" --repo "$repository" --title "$title" --body-file "$body" \
      --milestone "$milestone" "${edit_label_args[@]}" >/dev/null
    printf 'Updated %s: #%s\n' "$key" "$number"
  fi
done < <(jq -r '.issues[] | [.id, .title, .milestone, (.labels | join(",")), (.depends_on | join(" "))] | @tsv' "$FP_MANIFEST")

# Resolve dependencies only after every issue has a stable GitHub number.
fp_fetch_issues "$repository" "$workdir/issues.json"
while IFS=$'\t' read -r key title milestone labels dependencies; do
  number="$(fp_issue_number "$workdir/issues.json" "$key")"
  [[ -n "$number" ]] || fp_die "Cannot find newly synchronized issue $key."
  relative_body="$(jq -r --arg key "$key" '.issues[] | select(.id == $key) | .body' "$FP_MANIFEST")"
  cp "$FP_ROOT/planning/issues/$relative_body" "$workdir/$key.md"
  for dependency in $dependencies; do
    dependency_number="$(fp_issue_number "$workdir/issues.json" "$dependency")"
    [[ -n "$dependency_number" ]] || fp_die "Cannot resolve dependency $dependency for $key."
    sed "/^\*\*Függőségek:\*\*/ s/$dependency/#$dependency_number/g" "$workdir/$key.md" >"$workdir/$key.resolved.md"
    mv "$workdir/$key.resolved.md" "$workdir/$key.md"
  done
  gh issue edit "$number" --repo "$repository" --body-file "$workdir/$key.md" >/dev/null
  printf 'Resolved dependencies for %s in #%s.\n' "$key" "$number"
done < <(jq -r '.issues[] | [.id, .title, .milestone, (.labels | join(",")), (.depends_on | join(" "))] | @tsv' "$FP_MANIFEST")

printf 'Issue synchronization complete. No issue was closed automatically.\n'
