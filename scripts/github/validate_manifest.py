#!/usr/bin/env python3
"""Validate the canonical FitPulse issue manifest using only the standard library."""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

ISSUE_KEY = re.compile(r"^FP-\d{3}$")
MARKER = re.compile(r"<!--\s*fitpulse:issue-key=(FP-\d{3})\s*-->")
REQUIRED_FIELDS = {
    "id",
    "title",
    "body",
    "category",
    "labels",
    "milestone",
    "priority",
    "depends_on",
    "acceptance_summary",
    "evidence_requirements",
}
REQUIRED_HEADINGS = (
    "## Cél",
    "## Elvégzendő munka",
    "## Elfogadási kritériumok",
    "## Bizonyíték és átadás",
)


def validate_manifest(manifest_path: Path) -> list[str]:
    """Return every validation error found in the manifest and its bodies."""
    errors: list[str] = []
    manifest_path = manifest_path.resolve()
    base = manifest_path.parent

    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return [f"Manifest not found: {manifest_path}"]
    except (OSError, json.JSONDecodeError) as exc:
        return [f"Cannot read manifest {manifest_path}: {exc}"]

    if not isinstance(manifest, dict):
        return ["Manifest root must be a JSON object"]
    if manifest.get("schema_version") != 2:
        errors.append("schema_version must be 2")
    if not isinstance(manifest.get("repository"), str) or not re.fullmatch(
        r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", manifest.get("repository", "")
    ):
        errors.append("repository must use owner/name format")

    issues = manifest.get("issues")
    if not isinstance(issues, list) or not issues:
        return errors + ["issues must be a non-empty array"]

    by_id: dict[str, dict] = {}
    dependencies: dict[str, list[str]] = {}
    for position, issue in enumerate(issues):
        location = f"issues[{position}]"
        if not isinstance(issue, dict):
            errors.append(f"{location}: must be an object")
            continue
        missing = sorted(REQUIRED_FIELDS - issue.keys())
        if missing:
            errors.append(f"{location}: missing fields: {', '.join(missing)}")
        key = issue.get("id")
        if not isinstance(key, str) or not ISSUE_KEY.fullmatch(key):
            errors.append(f"{location}: invalid issue id {key!r}")
            continue
        location = key
        if key in by_id:
            errors.append(f"{key}: duplicate issue id")
            continue
        by_id[key] = issue

        title = issue.get("title")
        if not isinstance(title, str) or not title.startswith(f"{key} - "):
            errors.append(f"{key}: title must start with '{key} - '")
        if issue.get("priority") not in {"P0", "P1", "P2"}:
            errors.append(f"{key}: priority must be P0, P1, or P2")
        if not isinstance(issue.get("milestone"), str) or not issue["milestone"].strip():
            errors.append(f"{key}: milestone must be a non-empty string")
        if not isinstance(issue.get("category"), str) or not issue["category"]:
            errors.append(f"{key}: category must be a non-empty string")

        labels = issue.get("labels")
        if not isinstance(labels, list) or not all(isinstance(label, str) for label in labels):
            errors.append(f"{key}: labels must be an array of strings")
            labels = []
        if len(labels) != len(set(labels)):
            errors.append(f"{key}: duplicate labels")
        for required_label in (f"type: {issue.get('category')}", f"priority: {issue.get('priority')}", "status: planned"):
            if required_label not in labels:
                errors.append(f"{key}: missing label {required_label!r}")
        if not any(label.startswith("area: ") for label in labels):
            errors.append(f"{key}: at least one area label is required")

        deps = issue.get("depends_on")
        if not isinstance(deps, list) or not all(isinstance(dep, str) and ISSUE_KEY.fullmatch(dep) for dep in deps):
            errors.append(f"{key}: depends_on must contain only FP-XXX keys")
            deps = []
        if len(deps) != len(set(deps)):
            errors.append(f"{key}: duplicate dependency")
        if key in deps:
            errors.append(f"{key}: issue cannot depend on itself")
        dependencies[key] = deps

        summary = issue.get("acceptance_summary")
        if not isinstance(summary, list) or not summary or not all(isinstance(item, str) and item.strip() for item in summary):
            errors.append(f"{key}: acceptance_summary must be a non-empty string array")
        if not isinstance(issue.get("evidence_requirements"), str) or not issue["evidence_requirements"].strip():
            errors.append(f"{key}: evidence_requirements must be a non-empty string")

        body_value = issue.get("body")
        if not isinstance(body_value, str) or not body_value:
            errors.append(f"{key}: body must be a non-empty relative path")
            continue
        body_path = Path(body_value)
        if body_path.is_absolute() or ".." in body_path.parts:
            errors.append(f"{key}: body path must stay below the manifest directory")
            continue
        resolved_body = (base / body_path).resolve()
        try:
            resolved_body.relative_to(base.resolve())
        except ValueError:
            errors.append(f"{key}: body path escapes the manifest directory")
            continue
        try:
            body = resolved_body.read_text(encoding="utf-8")
        except FileNotFoundError:
            errors.append(f"{key}: body not found: {body_value}")
            continue
        except OSError as exc:
            errors.append(f"{key}: cannot read body {body_value}: {exc}")
            continue
        markers = MARKER.findall(body)
        if markers != [key]:
            errors.append(f"{key}: body must contain exactly one matching stable-key marker")
        for heading in REQUIRED_HEADINGS:
            if heading not in body.splitlines():
                errors.append(f"{key}: body is missing heading {heading!r}")
        for metadata in ("**Mérföldkő:**", "**Prioritás:**", "**Függőségek:**"):
            if metadata not in body:
                errors.append(f"{key}: body is missing metadata {metadata}")

    for key, deps in dependencies.items():
        for dep in deps:
            if dep not in by_id:
                errors.append(f"{key}: unknown dependency {dep}")

    state: dict[str, int] = {}
    path: list[str] = []

    def visit(key: str) -> None:
        if state.get(key) == 2:
            return
        if state.get(key) == 1:
            start = path.index(key) if key in path else 0
            cycle = path[start:] + [key]
            errors.append(f"Dependency cycle detected: {' -> '.join(cycle)}")
            return
        state[key] = 1
        path.append(key)
        for dep in dependencies.get(key, []):
            if dep in by_id:
                visit(dep)
        path.pop()
        state[key] = 2

    for key in by_id:
        visit(key)
    return errors


def main() -> int:
    default = Path(__file__).resolve().parents[2] / "planning/issues/manifest.json"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", nargs="?", type=Path, default=default)
    args = parser.parse_args()
    errors = validate_manifest(args.manifest)
    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        print(f"Validation failed with {len(errors)} error(s).", file=sys.stderr)
        return 1
    print(f"Manifest valid: {args.manifest}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
