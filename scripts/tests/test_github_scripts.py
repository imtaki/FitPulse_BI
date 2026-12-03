from __future__ import annotations

import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class GitHubScriptTests(unittest.TestCase):
    def test_bootstrap_defaults_to_dry_run_and_covers_all_issues(self) -> None:
        result = subprocess.run(
            [str(ROOT / "scripts/github/bootstrap_github.sh")],
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        keys = re.findall(r"Would synchronize (FP-\d{3})", result.stdout)
        self.assertEqual(len(keys), 47)
        self.assertEqual(len(set(keys)), 47)
        self.assertIn("Dry run complete", result.stdout)

    def test_completion_requires_pr_and_evidence(self) -> None:
        result = subprocess.run(
            [str(ROOT / "scripts/github/complete_issue.sh"), "FP-001"],
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Usage:", result.stderr)

    def test_valid_completion_dry_run_does_not_require_authentication(self) -> None:
        result = subprocess.run(
            [
                str(ROOT / "scripts/github/complete_issue.sh"),
                "FP-001",
                "--pr",
                "https://github.com/imtaki/FitPulse_BI/pull/123",
                "--evidence",
                "docs/evidence/FP-001.md",
            ],
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("DRY RUN", result.stdout)

    def test_valid_completion_dry_run_without_evidence(self) -> None:
        result = subprocess.run(
            [
                str(ROOT / "scripts/github/complete_issue.sh"),
                "FP-001",
                "--pr",
                "https://github.com/imtaki/FitPulse_BI/pull/123",
            ],
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("DRY RUN", result.stdout)

    def test_next_issue_returns_open_work_with_closed_dependencies(self) -> None:
        issues = [self.github_issue("FP-001", "CLOSED"), self.github_issue("FP-002", "OPEN")]
        result = self.run_with_mock_github("next_issue.sh", issues)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("FP-002\t#2\tP0", result.stdout)

    def test_audit_detects_duplicate_markers(self) -> None:
        manifest = json.loads((ROOT / "planning/issues/manifest.json").read_text(encoding="utf-8"))
        issues = [self.github_issue(issue["id"], "OPEN") for issue in manifest["issues"]]
        duplicate = self.github_issue("FP-001", "OPEN")
        duplicate["number"] = 1001
        issues.append(duplicate)
        result = self.run_with_mock_github("audit_issues.sh", issues)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("FP-001 has 2 duplicate markers", result.stderr)

    def test_audit_detects_missing_issue(self) -> None:
        manifest = json.loads((ROOT / "planning/issues/manifest.json").read_text(encoding="utf-8"))
        issues = [self.github_issue(issue["id"], "OPEN") for issue in manifest["issues"] if issue["id"] != "FP-002"]
        result = self.run_with_mock_github("audit_issues.sh", issues)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("FP-002 is missing from GitHub", result.stderr)

    @staticmethod
    def github_issue(key: str, state: str) -> dict:
        manifest = json.loads((ROOT / "planning/issues/manifest.json").read_text(encoding="utf-8"))
        issue = next(item for item in manifest["issues"] if item["id"] == key)
        return {
            "id": f"ISSUE_{key}",
            "number": int(key[-3:]),
            "title": issue["title"],
            "body": f"<!-- fitpulse:issue-key={key} -->",
            "state": state,
            "labels": [{"name": label} for label in issue["labels"]],
            "milestone": {"title": issue["milestone"]},
            "url": f"https://github.com/imtaki/FitPulse_BI/issues/{int(key[-3:])}",
        }

    @staticmethod
    def run_with_mock_github(script: str, issues: list[dict]) -> subprocess.CompletedProcess:
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            issue_file = temp / "issues.json"
            issue_file.write_text(json.dumps(issues), encoding="utf-8")
            mock_gh = temp / "gh"
            mock_gh.write_text(
                "#!/usr/bin/env bash\n"
                "case \"$1 $2\" in\n"
                "  'auth status') exit 0 ;;\n"
                "  'repo view') printf '{}\\n' ;;\n"
                "  'issue list') cat \"$MOCK_ISSUES\" ;;\n"
                "  'issue view') printf '{\"comments\":[]}\\n' ;;\n"
                "  *) printf 'Unexpected mock gh call: %s\\n' \"$*\" >&2; exit 2 ;;\n"
                "esac\n",
                encoding="utf-8",
            )
            mock_gh.chmod(0o755)
            env = os.environ.copy()
            env["PATH"] = f"{temp}:{env['PATH']}"
            env["MOCK_ISSUES"] = str(issue_file)
            return subprocess.run(
                [str(ROOT / "scripts/github" / script)],
                cwd=ROOT,
                env=env,
                text=True,
                capture_output=True,
                check=False,
            )


if __name__ == "__main__":
    unittest.main()
