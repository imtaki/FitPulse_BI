from __future__ import annotations

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR_PATH = ROOT / "scripts/github/validate_manifest.py"
SPEC = importlib.util.spec_from_file_location("validate_manifest", VALIDATOR_PATH)
assert SPEC and SPEC.loader
VALIDATOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VALIDATOR)


class ManifestValidationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tempdir = tempfile.TemporaryDirectory()
        self.base = Path(self.tempdir.name)
        (self.base / "bodies").mkdir()

    def tearDown(self) -> None:
        self.tempdir.cleanup()

    def issue(self, key: str, dependencies: list[str] | None = None) -> dict:
        return {
            "id": key,
            "title": f"{key} - Test issue",
            "body": f"bodies/{key}.md",
            "category": "feature",
            "labels": ["type: feature", "area: github", "priority: P0", "status: planned"],
            "milestone": "M0 Foundation",
            "priority": "P0",
            "depends_on": dependencies or [],
            "acceptance_summary": ["Observable result"],
            "evidence_requirements": "Attach sanitized evidence.",
        }

    def body(self, key: str) -> str:
        return (
            f"<!-- fitpulse:issue-key={key} -->\n\n"
            "**Mérföldkő:** M0 Foundation  \n"
            "**Prioritás:** P0  \n"
            "**Függőségek:** nincs\n\n"
            "## Cél\n\nTeszt.\n\n"
            "## Elvégzendő munka\n\n- Munka.\n\n"
            "## Elfogadási kritériumok\n\n- Eredmény.\n\n"
            "## Bizonyíték és átadás\n\nBizonyíték.\n"
        )

    def write_manifest(self, issues: list[dict], write_bodies: bool = True) -> Path:
        if write_bodies:
            for issue in issues:
                (self.base / issue["body"]).write_text(self.body(issue["id"]), encoding="utf-8")
        path = self.base / "manifest.json"
        path.write_text(json.dumps({"schema_version": 2, "repository": "owner/repo", "issues": issues}), encoding="utf-8")
        return path

    def test_valid_manifest_and_dependency_chain(self) -> None:
        path = self.write_manifest([self.issue("FP-001"), self.issue("FP-002", ["FP-001"])])
        self.assertEqual(VALIDATOR.validate_manifest(path), [])

    def test_duplicate_issue_key_is_rejected(self) -> None:
        path = self.write_manifest([self.issue("FP-001"), self.issue("FP-001")])
        self.assertTrue(any("duplicate issue id" in error for error in VALIDATOR.validate_manifest(path)))

    def test_missing_body_is_rejected(self) -> None:
        path = self.write_manifest([self.issue("FP-001")], write_bodies=False)
        self.assertTrue(any("body not found" in error for error in VALIDATOR.validate_manifest(path)))

    def test_unknown_dependency_is_rejected(self) -> None:
        path = self.write_manifest([self.issue("FP-001", ["FP-999"])])
        self.assertTrue(any("unknown dependency FP-999" in error for error in VALIDATOR.validate_manifest(path)))

    def test_dependency_cycle_is_rejected(self) -> None:
        path = self.write_manifest([
            self.issue("FP-001", ["FP-002"]),
            self.issue("FP-002", ["FP-001"]),
        ])
        self.assertTrue(any("Dependency cycle detected" in error for error in VALIDATOR.validate_manifest(path)))

    def test_wrong_stable_marker_is_rejected(self) -> None:
        issue = self.issue("FP-001")
        path = self.write_manifest([issue])
        (self.base / issue["body"]).write_text(self.body("FP-999"), encoding="utf-8")
        self.assertTrue(any("matching stable-key marker" in error for error in VALIDATOR.validate_manifest(path)))


if __name__ == "__main__":
    unittest.main()
