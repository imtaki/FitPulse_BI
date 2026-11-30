#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

fp_parse_apply "$@"
fp_require_github
fp_require_repository
repository="$(fp_repo)"
workdir="$(mktemp -d -t fitpulse-management.XXXXXX)"
trap 'rm -rf "$workdir"' EXIT
fp_fetch_issues "$repository" "$workdir/issues.json"

{
  printf '## Issue-állapot\n\n'
  printf 'Frissítve (UTC): `%s`  \n' "$(date -u '+%Y-%m-%d %H:%M:%S')"
  printf 'Repó: `%s`\n\n' "$repository"
  printf '| Kulcs | GitHub | Állapot | Mérföldkő | Prioritás |\n'
  printf '| --- | --- | --- | --- | --- |\n'
  while IFS=$'\t' read -r key title milestone priority; do
    number="$(fp_issue_number "$workdir/issues.json" "$key")"
    state="$(fp_issue_state "$workdir/issues.json" "$key")"
    if [[ -z "$number" ]]; then
      printf '| %s | Hiányzik | Nem szinkronizált | %s | %s |\n' "$key" "$milestone" "$priority"
    else
      case "$state" in
        OPEN) translated='Nyitott' ;;
        CLOSED) translated='Lezárt' ;;
        *) translated="$state" ;;
      esac
      printf '| %s | [#%s](https://github.com/%s/issues/%s) | %s | %s | %s |\n' \
        "$key" "$number" "$repository" "$number" "$translated" "$milestone" "$priority"
    fi
  done < <(jq -r '.issues[] | [.id, .title, .milestone, .priority] | @tsv' "$FP_MANIFEST")
  printf '\nAz állapottáblázat a kézzel rögzített blokkolókat és döntéseket nem írja felül.\n'
} >"$workdir/generated.md"

if (( FP_APPLY == 0 )); then
  cat "$workdir/generated.md"
  exit 0
fi

awk -v generated="$workdir/generated.md" '
  $0 == "<!-- fitpulse:management:start -->" {
    print
    while ((getline line < generated) > 0) print line
    skip = 1
    next
  }
  $0 == "<!-- fitpulse:management:end -->" {
    skip = 0
    print
    next
  }
  !skip { print }
' "$FP_ROOT/MANAGEMENT.md" >"$workdir/MANAGEMENT.md"
cmp -s "$workdir/MANAGEMENT.md" "$FP_ROOT/MANAGEMENT.md" || cp "$workdir/MANAGEMENT.md" "$FP_ROOT/MANAGEMENT.md"
printf 'Updated only the marked status section of MANAGEMENT.md.\n'
