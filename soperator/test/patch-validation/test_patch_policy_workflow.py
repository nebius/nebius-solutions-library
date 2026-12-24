import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
WORKFLOW = ROOT / ".github/workflows/soperator-patch-policy.yml"


def release(tag, **kwargs):
    return {"tag_name": tag, "draft": False, "prerelease": False, "published_at": "2026-01-01", **kwargs}


class RecipeBaselineTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        workflow = json.loads(subprocess.check_output(["yq", "-o=json", ".", WORKFLOW]))
        cls.trigger = workflow["on"]["pull_request"]
        steps = workflow["jobs"]["validate"]["steps"]
        cls.script = next(step["run"] for step in steps if step.get("id") == "baseline")

    def select(self, branch, pages=None):
        # A failed API call can still produce a syntactically valid empty page.
        gh = "gh() { echo '[[]]'; return 1; }" if pages is None else "gh() { cat; }"
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "output"
            summary = Path(directory) / "summary"
            subprocess.run(
                ["bash", "-eo", "pipefail", "-c", gh + "\n" + self.script],
                cwd=ROOT, check=True, text=True, capture_output=True, input=json.dumps(pages),
                env=dict(os.environ, BASE_REF=branch, GITHUB_REPOSITORY="nebius/nebius-solutions-library",
                         GITHUB_OUTPUT=str(output), GITHUB_STEP_SUMMARY=str(summary)),
            )
            outputs = dict(line.split("=", 1) for line in output.read_text().splitlines())
            return outputs["tag"], summary.read_text()

    def test_main_self_validates_only_recipe_changes_without_querying_releases(self):
        self.assertIn("main", self.trigger["branches"])
        self.assertEqual(self.trigger["paths"], ["soperator/**"])
        tag, summary = self.select("main")
        self.assertEqual(tag, "")
        self.assertIn("Self-validation", summary)

    def test_unreleased_line_self_validates(self):
        pages = [[release("soperator-v5.0.0-1"), release("soperator-v5.1.0-1", prerelease=True)]]
        tag, summary = self.select("soperator-release-5.1", pages)
        self.assertEqual(tag, "")
        self.assertIn("Self-validation", summary)

    def test_published_line_uses_latest_stable_recipe_across_pages(self):
        pages = [[release("soperator-v5.0.0-2")], [release("soperator-v5.0.0-10")]]
        tag, summary = self.select("soperator-release-5.0", pages)
        self.assertEqual(tag, "soperator-v5.0.0-10")
        self.assertIn(tag, summary)

    def test_failed_or_invalid_release_lookup_cannot_enable_self_validation(self):
        for pages in (None, [None], [[release("soperator-v5.0.1-r2")]]):
            with self.subTest(pages=pages), self.assertRaises(subprocess.CalledProcessError):
                self.select("soperator-release-5.0", pages)
