#!/usr/bin/env bash
# Shared helpers for FitPulse GitHub governance scripts.

FP_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FP_MANIFEST="$FP_ROOT/planning/issues/manifest.json"
FP_APPLY=0

fp_die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

fp_parse_apply() {
  local argument
  for argument in "$@"; do
    case "$argument" in
      --apply) FP_APPLY=1 ;;
      --dry-run) FP_APPLY=0 ;;
      *) fp_die "Unknown argument: $argument. Use --dry-run or --apply." ;;
    esac
  done
  if (( FP_APPLY == 0 )); then
    printf 'DRY RUN: no GitHub changes will be made. Re-run with --apply to execute.\n'
  fi
}

fp_require_python() {
  command -v python3 >/dev/null 2>&1 || fp_die "python3 is required."
}

fp_require_github() {
  command -v gh >/dev/null 2>&1 || fp_die "GitHub CLI (gh) is required."
  command -v jq >/dev/null 2>&1 || fp_die "jq is required."
  gh auth status >/dev/null 2>&1 || fp_die "GitHub authentication is missing. Run: gh auth login"
}

fp_repo() {
  fp_require_python
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["repository"])' "$FP_MANIFEST"
}

fp_require_repository() {
  local repository
  repository="$(fp_repo)"
  gh repo view "$repository" --json nameWithOwner >/dev/null 2>&1 || \
    fp_die "Cannot access repository $repository with the current GitHub identity."
}

fp_validate_manifest() {
  fp_require_python
  python3 "$FP_ROOT/scripts/github/validate_manifest.py" "$FP_MANIFEST"
}

fp_issue_number() {
  local issues_file="$1"
  local key="$2"
  jq -r --arg marker "<!-- fitpulse:issue-key=$key -->" \
    '[.[] | select(.body | contains($marker))][0].number // empty' "$issues_file"
}

fp_issue_state() {
  local issues_file="$1"
  local key="$2"
  jq -r --arg marker "<!-- fitpulse:issue-key=$key -->" \
    '[.[] | select(.body | contains($marker))][0].state // empty' "$issues_file"
}

fp_print_command() {
  printf ' +'
  printf ' %q' "$@"
  printf '\n'
}

fp_fetch_issues() {
  local repository="$1"
  local destination="$2"
  gh issue list --repo "$repository" --state all --limit 1000 \
    --json id,number,title,body,state,labels,milestone,url >"$destination"
}
