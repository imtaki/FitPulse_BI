#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

fp_parse_apply "$@"
fp_validate_manifest
mode="--dry-run"
(( FP_APPLY == 0 )) || mode="--apply"

script_dir="$FP_ROOT/scripts/github"
"$script_dir/bootstrap_labels.sh" "$mode"
"$script_dir/bootstrap_milestones.sh" "$mode"
"$script_dir/sync_issues.sh" "$mode"
"$script_dir/sync_project.sh" "$mode"

if (( FP_APPLY )); then
  "$script_dir/audit_issues.sh"
  "$script_dir/render_management.sh" --apply
  printf 'GitHub bootstrap complete.\n'
else
  printf 'Dry run complete. Authenticate with gh auth login before using --apply.\n'
fi
