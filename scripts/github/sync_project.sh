#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

fp_parse_apply "$@"
command -v jq >/dev/null 2>&1 || fp_die "jq is required."
project_config="$FP_ROOT/planning/project.json"
[[ -f "$project_config" ]] || fp_die "planning/project.json is missing."
project_title="$(jq -r '.name' "$project_config")"
default_status="$(jq -r '.default_status' "$project_config")"
repository="$(fp_repo)"

if (( FP_APPLY == 0 )); then
  printf '[dry-run] Would find or create Projects V2 project %s for %s.\n' "$project_title" "$repository"
  printf '[dry-run] Would ensure Status options and add each manifest issue exactly once with status %s.\n' "$default_status"
  exit 0
fi

fp_require_github
fp_require_repository
fp_validate_manifest
workdir="$(mktemp -d -t fitpulse-project.XXXXXX)"
trap 'rm -rf "$workdir"' EXIT

fp_graphql() {
  local query="$1"
  local variables="$2"
  local output="$3"
  jq -n --arg query "$query" --argjson variables "$variables" \
    '{query: $query, variables: $variables}' >"$workdir/request.json"
  gh api graphql --input "$workdir/request.json" >"$output"
}

gh api "repos/$repository" >"$workdir/repository.json"
owner="$(jq -r '.owner.login' "$workdir/repository.json")"
owner_type="$(jq -r '.owner.type' "$workdir/repository.json")"
owner_id="$(jq -r '.owner.node_id' "$workdir/repository.json")"
case "$owner_type" in
  User) owner_query='user' ;;
  Organization) owner_query='organization' ;;
  *) fp_die "Unsupported repository owner type: $owner_type" ;;
esac

read -r -d '' owner_projects_query <<'GRAPHQL' || true
query($login: String!) {
  user(login: $login) { id projectsV2(first: 100) { nodes { id title number url } } }
  organization(login: $login) { id projectsV2(first: 100) { nodes { id title number url } } }
}
GRAPHQL
fp_graphql "$owner_projects_query" "$(jq -n --arg login "$owner" '{login: $login}')" "$workdir/projects.json"
project_id="$(jq -r --arg title "$project_title" --arg owner "$owner_query" '.data[$owner].projectsV2.nodes | map(select(.title == $title)) | if length > 1 then error("Duplicate project titles") else .[0].id // empty end' "$workdir/projects.json")"
project_url="$(jq -r --arg title "$project_title" --arg owner "$owner_query" '.data[$owner].projectsV2.nodes | map(select(.title == $title)) | .[0].url // empty' "$workdir/projects.json")"

if [[ -z "$project_id" ]]; then
  read -r -d '' create_project_query <<'GRAPHQL' || true
mutation($ownerId: ID!, $title: String!) {
  createProjectV2(input: {ownerId: $ownerId, title: $title}) {
    projectV2 { id number url }
  }
}
GRAPHQL
  fp_graphql "$create_project_query" "$(jq -n --arg ownerId "$owner_id" --arg title "$project_title" '{ownerId: $ownerId, title: $title}')" "$workdir/created-project.json"
  project_id="$(jq -r '.data.createProjectV2.projectV2.id' "$workdir/created-project.json")"
  project_url="$(jq -r '.data.createProjectV2.projectV2.url' "$workdir/created-project.json")"
  printf 'Created project: %s\n' "$project_url"
else
  printf 'Found existing project: %s\n' "$project_url"
fi

read -r -d '' project_details_query <<'GRAPHQL' || true
query($id: ID!) {
  node(id: $id) {
    ... on ProjectV2 {
      id url
      fields(first: 100) {
        nodes {
          __typename
          ... on ProjectV2Field { id name }
          ... on ProjectV2SingleSelectField { id name options { id name color description } }
          ... on ProjectV2IterationField { id name }
        }
      }
      items(first: 100) {
        nodes { id content { __typename ... on Issue { id number } } }
      }
    }
  }
}
GRAPHQL
fp_graphql "$project_details_query" "$(jq -n --arg id "$project_id" '{id: $id}')" "$workdir/project-details.json"
status_field_id="$(jq -r '.data.node.fields.nodes[] | select(.__typename == "ProjectV2SingleSelectField" and .name == "Status") | .id' "$workdir/project-details.json" | head -n 1)"

if [[ -z "$status_field_id" ]]; then
  options="$(jq -c '[.status_options[] | {name: ., color: "GRAY", description: ""}]' "$project_config")"
  read -r -d '' create_field_query <<'GRAPHQL' || true
mutation($projectId: ID!, $options: [ProjectV2SingleSelectFieldOptionInput!]) {
  createProjectV2Field(input: {projectId: $projectId, name: "Status", dataType: SINGLE_SELECT, singleSelectOptions: $options}) {
    projectV2Field { ... on ProjectV2SingleSelectField { id } }
  }
}
GRAPHQL
  fp_graphql "$create_field_query" "$(jq -n --arg projectId "$project_id" --argjson options "$options" '{projectId: $projectId, options: $options}')" "$workdir/created-field.json"
  printf 'Created Status field with canonical options.\n'
else
  missing_options="$(jq --argjson field "$(jq -c '.data.node.fields.nodes[] | select(.__typename == "ProjectV2SingleSelectField" and .name == "Status")' "$workdir/project-details.json" | head -n 1)" \
    '[.status_options[] as $desired | select(($field.options // []) | map(.name) | index($desired) | not)] | length' "$project_config")"
  if (( missing_options > 0 )); then
    field_json="$(jq -c '.data.node.fields.nodes[] | select(.__typename == "ProjectV2SingleSelectField" and .name == "Status")' "$workdir/project-details.json" | head -n 1)"
    options="$(jq -c --argjson field "$field_json" '($field.options // []) as $existing | $existing + [.status_options[] as $desired | select($existing | map(.name) | index($desired) | not) | {name: $desired, color: "GRAY", description: ""}]' "$project_config")"
    read -r -d '' update_field_query <<'GRAPHQL' || true
mutation($fieldId: ID!, $options: [ProjectV2SingleSelectFieldOptionInput!]) {
  updateProjectV2Field(input: {fieldId: $fieldId, name: "Status", singleSelectOptions: $options}) {
    projectV2Field { ... on ProjectV2SingleSelectField { id } }
  }
}
GRAPHQL
    fp_graphql "$update_field_query" "$(jq -n --arg fieldId "$status_field_id" --argjson options "$options" '{fieldId: $fieldId, options: $options}')" "$workdir/updated-field.json"
    printf 'Added %s missing Status option(s).\n' "$missing_options"
  fi
fi

# Re-read field and item IDs after any schema changes.
fp_graphql "$project_details_query" "$(jq -n --arg id "$project_id" '{id: $id}')" "$workdir/project-details.json"
status_field_id="$(jq -r '.data.node.fields.nodes[] | select(.__typename == "ProjectV2SingleSelectField" and .name == "Status") | .id' "$workdir/project-details.json" | head -n 1)"
default_option_id="$(jq -r --arg status "$default_status" '.data.node.fields.nodes[] | select(.__typename == "ProjectV2SingleSelectField" and .name == "Status") | .options[] | select(.name == $status) | .id' "$workdir/project-details.json" | head -n 1)"
[[ -n "$status_field_id" && -n "$default_option_id" ]] || fp_die "Status field or default option is unavailable after synchronization."
fp_fetch_issues "$repository" "$workdir/issues.json"

while IFS= read -r key; do
  content_id="$(jq -r --arg marker "<!-- fitpulse:issue-key=$key -->" '[.[] | select(.body | contains($marker))][0].id // empty' "$workdir/issues.json")"
  [[ -n "$content_id" ]] || fp_die "Cannot add $key to the project because its GitHub issue is missing."
  existing_item="$(jq -r --arg contentId "$content_id" '[.data.node.items.nodes[] | select(.content.id == $contentId)] | length' "$workdir/project-details.json")"
  if (( existing_item > 0 )); then
    printf 'Project item already exists: %s\n' "$key"
    continue
  fi
  read -r -d '' add_item_query <<'GRAPHQL' || true
mutation($projectId: ID!, $contentId: ID!) {
  addProjectV2ItemById(input: {projectId: $projectId, contentId: $contentId}) { item { id } }
}
GRAPHQL
  fp_graphql "$add_item_query" "$(jq -n --arg projectId "$project_id" --arg contentId "$content_id" '{projectId: $projectId, contentId: $contentId}')" "$workdir/added-item.json"
  item_id="$(jq -r '.data.addProjectV2ItemById.item.id' "$workdir/added-item.json")"
  [[ -n "$item_id" && "$item_id" != "null" ]] || fp_die "Could not add $key to the project."
  read -r -d '' set_status_query <<'GRAPHQL' || true
mutation($projectId: ID!, $itemId: ID!, $fieldId: ID!, $optionId: String!) {
  updateProjectV2ItemFieldValue(input: {projectId: $projectId, itemId: $itemId, fieldId: $fieldId, value: {singleSelectOptionId: $optionId}}) {
    projectV2Item { id }
  }
}
GRAPHQL
  fp_graphql "$set_status_query" "$(jq -n --arg projectId "$project_id" --arg itemId "$item_id" --arg fieldId "$status_field_id" --arg optionId "$default_option_id" '{projectId: $projectId, itemId: $itemId, fieldId: $fieldId, optionId: $optionId}')" "$workdir/updated-item.json"
  printf 'Added %s to project with status %s.\n' "$key" "$default_status"
done < <(jq -r '.issues[].id' "$FP_MANIFEST")

printf 'Project synchronization complete: %s\n' "$project_url"
