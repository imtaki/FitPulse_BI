#!/usr/bin/env python3
"""Run offline repository metadata validation for local development and CI."""

from __future__ import annotations

import importlib.util
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VALIDATOR_PATH = ROOT / "scripts/github/validate_manifest.py"
SPEC = importlib.util.spec_from_file_location("validate_manifest", VALIDATOR_PATH)
assert SPEC and SPEC.loader
VALIDATOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VALIDATOR)


def load_json(path: Path):
    with path.open(encoding="utf-8") as handle:
        return json.load(handle)


def main() -> int:
    errors = VALIDATOR.validate_manifest(ROOT / "planning/issues/manifest.json")
    try:
        manifest = load_json(ROOT / "planning/issues/manifest.json")
        labels = load_json(ROOT / "planning/labels.json")
        milestones = load_json(ROOT / "planning/milestones.json")
        project = load_json(ROOT / "planning/project.json")
    except (OSError, json.JSONDecodeError) as exc:
        print(f"ERROR: Cannot load planning metadata: {exc}", file=sys.stderr)
        return 1

    if len(manifest.get("issues", [])) != 47:
        errors.append("The canonical catalog must contain exactly 47 issues")
    label_names = {item.get("name") for item in labels}
    milestone_names = {item.get("title") for item in milestones}
    for issue in manifest.get("issues", []):
        for label in issue.get("labels", []):
            if label not in label_names:
                errors.append(f"{issue.get('id')}: label is absent from labels.json: {label}")
        if issue.get("milestone") not in milestone_names:
            errors.append(f"{issue.get('id')}: milestone is absent from milestones.json: {issue.get('milestone')}")
    expected_statuses = ["Backlog", "Ready", "In progress", "Review", "Blocked", "Done"]
    if project.get("status_options") != expected_statuses:
        errors.append("project.json status_options do not match the governance contract")
    if project.get("default_status") not in expected_statuses:
        errors.append("project.json default_status is invalid")

    for relative in (
        "README.md",
        "CONTRIBUTING.md",
        "MANAGEMENT.md",
        "docs/specification.md",
        "docs/github-governance.md",
        ".github/PULL_REQUEST_TEMPLATE.md",
    ):
        if not (ROOT / relative).is_file():
            errors.append(f"Required repository document is missing: {relative}")
    management = (ROOT / "MANAGEMENT.md").read_text(encoding="utf-8")
    if management.count("<!-- fitpulse:management:start -->") != 1 or management.count("<!-- fitpulse:management:end -->") != 1:
        errors.append("MANAGEMENT.md must contain one generated-section marker pair")

    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        print(f"Repository validation failed with {len(errors)} error(s).", file=sys.stderr)
        return 1
    print("Repository metadata valid: 47 issues, labels, milestones, project, and handoff documents.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
