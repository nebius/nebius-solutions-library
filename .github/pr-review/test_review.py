"""Offline contract tests. No live credentials, model calls or GitHub requests."""
import contextlib
import io
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import collect
import gate
import policy
import post
import record
import review
import scan
import verify

HEAD, TOOL, TREE = "a" * 40, "b" * 40, "c" * 40
REPO = "example/library"
KEY = "synthetic" + "GatewayValue123456789"
EVENT = dict(state="open", draft=False, title="Example", body="Change", labels=[],
             head=dict(sha=HEAD, repo=dict(full_name=REPO)),
             base=dict(ref="main", repo=dict(full_name=REPO)))
PATCH = b"diff --git a/main.tf b/main.tf\n--- a/main.tf\n+++ b/main.tf\n@@ -3,2 +3,2 @@\n same\n-old\n+new\n"


def finding(rule="MOD-1", level="blocker"):
    return dict(rule=rule, level=level, file="main.tf", line=4, side="old", verified=True,
                source="module", title="Removed output", trigger="The caller reads an output.",
                reasoning="The reference now fails.", fix="Restore the output.", how_to_verify="")


class ReviewTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.enterContext(contextlib.chdir(tmp.name))
        if not os.getenv("TEST_GITLEAKS"):
            self.enterContext(patch("scan.external_scan"))
        self.enterContext(patch.dict(os.environ, REPO=REPO, PR="7", HEAD_SHA=HEAD, GITHUB_SHA=TOOL,
                                     GITHUB_SERVER_URL="https://github.com", GITHUB_RUN_ID="8",
                                     GITHUB_EVENT_PATH="event.json", GITHUB_OUTPUT="step-output", LEAK_CHECK_VALUE=KEY,
                                     GH_TOKEN="", GITHUB_TOKEN="", PRACTICE=""))
        self.scope = dict(head=HEAD, tool=TOOL, mode="builtin", files=1, fmt="Not run", behind="",
                          omitted_bytes=0, omitted_files=0, pr="7")
        modules = sorted({m for m, _, _ in policy.load().values()})
        self.report = dict(findings=[], validation=dict(mode="builtin", modules=modules,
                                                        gaps=[], uncovered=[], notes=[]))
        self.result = dict(scope=self.scope, report=self.report)
        self.valid = {("main.tf", "old", 4), ("main.tf", "new", 4)}

    def bundle(self):
        verify.BUNDLE.mkdir(parents=True)
        verify.OUT.mkdir()
        self.meta = dict(head_sha=HEAD, tool_sha=TOOL, diff_truncated=False, fmt="Not run",
                         omitted_bytes=0, files=[dict(file="main.tf", bytes=len(PATCH),
                                                    included_bytes=len(PATCH), omitted_bytes=0)])
        (verify.BUNDLE / "diff.patch").write_bytes(PATCH)
        (verify.BUNDLE / "base-age.json").write_text('{"far_behind":false}')
        (verify.BUNDLE / "mode").write_text("builtin")
        (verify.BUNDLE / "builtin-review.md").write_text("Done\nREVIEW_COMPLETE")
        (verify.BUNDLE / "pr.json").write_text(json.dumps(self.meta))
        (verify.OUT / "findings.json").write_text(json.dumps(self.report))

    def evaluate(self):
        return verify.evaluate(self.report, self.scope, self.valid)

    def test_gate(self):
        self.assertIsNone(gate.exclusion(EVENT, REPO, HEAD))
        for change in (dict(draft=True), dict(labels=[dict(name="sOpErator")]),
                       dict(state="closed"), dict(title="SCHED-7"), dict(head=dict(repo=None)),
                       dict(base=dict(ref="lab", repo=dict(full_name=REPO)))):
            self.assertTrue(gate.exclusion(dict(EVENT, **change), REPO, HEAD))

    @patch("verify.scan")
    def test_complete_then_contradictory_comment(self, _):
        self.bundle()
        verify.verify()
        self.assertIn("No blocking findings detected", (verify.OUT / "comment.md").read_text())
        self.report["findings"].append(finding())
        (verify.OUT / "findings.json").write_text(json.dumps(self.report))
        with self.assertRaises(ValueError):
            verify.verify()

    @patch("verify.scan")
    def test_missing_or_malformed_report(self, _):
        self.bundle()
        path = verify.OUT / "findings.json"
        path.unlink()
        with self.assertRaises(ValueError):
            verify.verify()
        for bad in ("{", "{}", '{"findings": []}', '{"findings": [], "validation": {}}'):
            path.write_text(bad)
            with self.assertRaises(ValueError):
                verify.verify()

    @patch("verify.scan")
    def test_cut_diff_rejects_clean_comment(self, _):
        self.bundle()
        self.meta.update(diff_truncated=True, omitted_bytes=12)
        self.meta["files"][0].update(bytes=len(PATCH)+12, omitted_bytes=12)
        (verify.BUNDLE / "pr.json").write_text(json.dumps(self.meta))
        path = verify.OUT / "comment.md"
        path.write_text("Ready to approve")
        with self.assertRaises(ValueError):
            verify.verify()
        path.unlink()
        verify.verify()
        self.assertIn("Review incomplete", path.read_text())
        self.assertIn("12 omitted bytes", path.read_text())

    def test_invalid_evidence_and_scope(self):
        for field, wrong in [("line", 3), ("line", True), ("side", "unknown"), ("file", "absent.tf"),
                             ("level", "nit"), ("verified", False), ("title", ""),
                             ("rule", "unknown"), ("trigger", "ok\n## Blockers")]:
            self.report["findings"] = [dict(finding(), **{field: wrong})]
            with self.assertRaises((KeyError, ValueError)):
                self.evaluate()
        self.report["findings"] = []
        self.report["validation"]["modules"].pop()
        with self.assertRaises(ValueError):
            self.evaluate()

    def test_rule_pairs_and_pause_after_merge(self):
        for rule, (_, state, level) in policy.load().items():
            with self.subTest(rule=rule):
                self.report["findings"] = []
                self.assertEqual(sum(self.evaluate()[1]["findings"].values()), 0)
                self.report["findings"] = [dict(finding(rule, level), source="builtin")]
                if level == "validation":
                    with self.assertRaises(ValueError):
                        self.evaluate()
                    continue
                text, summary = self.evaluate()
                self.assertEqual(summary["findings"][level], int(state == "active"))
                self.assertEqual(rule in text, state != "paused")
        self.report["findings"] = [finding("URL-8"), finding("regression")]
        text, summary = self.evaluate()
        self.assertNotIn("URL-8", text)
        self.assertEqual(summary["findings"]["blocker"], 1)

    def test_advisory_and_malformed_policy(self):
        rules = policy.load()
        rules["URL-3"] = ("api-urls", "advisory", "suggestion")
        self.report["findings"] = [finding("URL-3", "suggestion")]
        with patch("verify.load", return_value=rules):
            text, summary = self.evaluate()
            self.assertIn("Advisory", text)
            self.assertEqual(summary["findings"]["suggestion"], 0)
        path = Path("modules")
        shutil.copytree(policy.MODULES, path)
        bad = path / "02-terraform.md"
        bad.write_text("module: terraform\n")
        with self.assertRaises(ValueError):
            policy.load(path)
        bad.unlink()
        with self.assertRaises(ValueError):
            policy.load(path)

    def test_fallback_and_gaps(self):
        self.report["validation"]["gaps"].append("Verify manifest rendering.")
        self.assertIn("Review incomplete", self.evaluate()[0])
        self.report["validation"]["gaps"].clear()
        self.report["validation"]["mode"] = self.scope["mode"] = "fallback"
        text, summary = self.evaluate()
        self.assertIn("fallback", text)
        self.assertEqual(summary["coverage"], "partial")
        self.report["findings"] = [finding()]
        text, summary = self.evaluate()
        self.assertIn("Blockers found", text)
        self.assertIn("Coverage incomplete", text)

    def test_private_data_and_scanner_failure(self):
        secret = "ghp_" + "X" * 36
        for bad in (secret, "synthetic" + "@example.org", KEY[::-1], KEY[:16],
                    "project-e0" + "x" * 18, "password=" + "fakeValue123456789"):
            with self.assertRaises(ValueError):
                scan.scan(bad.encode(), output=True, gateway=True)
        with patch("scan.external_scan", side_effect=FileNotFoundError):
            with self.assertRaises(FileNotFoundError):
                scan.scan(b"ordinary text")
        self.bundle()
        with patch("review.invoke", return_value=subprocess.CompletedProcess([], 0, b"usage message")):
            self.assertEqual(review.builtin(), "fallback")
        with patch("review.invoke", return_value=subprocess.CompletedProcess([], 0, (secret+"\nREVIEW_COMPLETE").encode())):
            with self.assertRaises(ValueError):
                review.builtin()
        self.assertFalse((verify.OUT / "result.json").exists())

    def test_hunk_limit_and_deletions(self):
        first = PATCH.replace(b"new", "café".encode())
        second = b"@@ -20 +20,0 @@\n-deleted\n"
        self.assertEqual(collect.excerpt(first+second, len(first)-2), b"")
        self.assertEqual(collect.excerpt(first+second, len(first)+4), first)
        data = first + second
        meta = dict(files=[dict(file="main.tf", included_bytes=len(data))])
        self.assertEqual(verify.locations(meta, data), self.valid | {("main.tf", "old", 20)})

    def test_pinned_snapshots_and_scan_beyond_cap(self):
        def git(*args):
            return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL).decode().strip()
        git("init", "-q")
        git("config", "user.name", "Fixture")
        git("config", "user.email", "fixture" + "@example.org")
        Path("caller.tf").write_text("old caller\n")
        git("add", ".")
        git("commit", "-qm", "base")
        base = git("rev-parse", "HEAD")
        Path("caller.tf").write_text("updated caller\n")
        Path("z.tf").write_text("ghp_" + "X" * 36)
        Path("link").symlink_to("caller.tf")
        git("add", ".")
        git("commit", "-qm", "head")
        head = git("rev-parse", "HEAD")
        collect.snapshot(head, Path("proposed"))
        self.assertEqual(Path("proposed/caller.tf").read_text(), "updated caller\n")
        self.assertFalse(Path("proposed/link").exists())
        with patch("collect.scan") as scanner:
            files, diff = collect.changes(base, head, 1)
            self.assertEqual(len(files), 3)
            self.assertEqual(diff, b"")
            self.assertEqual(scanner.call_count, 3)
            self.assertIn(b"X" * 36, scanner.call_args.args[0])
            with self.assertRaises(ValueError):
                collect.changes(head, head, 500)
        with patch("scan.external_scan"):
            with self.assertRaisesRegex(ValueError, "sensitive content"):
                collect.changes(base, head, 1)

    @patch("post.scan")
    def test_multiple_pages_and_late_exclusions(self, _):
        def previous(tree, number):
            return dict(id=number, user=dict(login="github-actions[bot]"),
                        body=f"{verify.MARKER}\n<!-- pr-review-automation-run commit={HEAD} tree={tree} -->")
        for tree, method in [(TREE, "PATCH"), (TOOL, "POST")]:
            pages = [[previous(TOOL, 1)], [previous(tree, 2)]]
            reads = [dict(tree=dict(sha=TREE)), pages]
            with patch("post.api", side_effect=reads+[EVENT, dict(id=3)]) as api:
                status, _, cid, summary = post.publish(self.result)
                self.assertEqual((status, cid), ("reviewed", 3))
                self.assertEqual(api.call_args.args[-1], method)
                if method == "PATCH":
                    self.assertTrue(api.call_args.args[0].endswith("/2"))
                self.assertIn(summary["verdict"], api.call_args.kwargs["body"])
            for event in (dict(EVENT, head=dict(EVENT["head"], sha=TOOL)), dict(EVENT, draft=True),
                          dict(EVENT, labels=[dict(name="Soperator")]), dict(EVENT, state="closed"),
                          dict(EVENT, base=dict(EVENT["base"], ref="test")), dict(EVENT, title="SCHED-1")):
                with patch("post.api", side_effect=reads+[event]) as api:
                    self.assertEqual(post.publish(self.result)[0], "stale")
                    self.assertEqual(api.call_count, 3)

    def test_record_no_model_text(self):
        with patch.dict(os.environ, RUN_STAGE="verify", RUN_STATUS="failed"):
            with contextlib.redirect_stdout(io.StringIO()):
                record.main()
            data = json.loads(Path(".review/record.json").read_text())
            self.assertEqual(data["reason"], "verify_failed")
            self.assertNotIn("verdict", data)
        self.report["findings"].append(finding())
        comment, summary = self.evaluate()
        with patch.dict(os.environ, RUN_STAGE="publish", RUN_STATUS="reviewed", COMMENT_ID="42",
                        SUMMARY=json.dumps(summary)), contextlib.redirect_stdout(io.StringIO()):
            record.main()
        data = json.loads(Path(".review/record.json").read_text())
        self.assertIn(data["verdict"], comment)
        self.assertEqual(data["comment_id"], 42)
        self.assertNotIn("Removed output", str(data))

    def test_unverified_consequence(self):
        self.report["findings"] = [dict(finding("consequence", "suggestion"), verified=False,
                                        how_to_verify="Check the selected runtime version.")]
        text, summary = self.evaluate()
        self.assertEqual(summary["coverage"], "partial")
        self.assertIn("Unverified. Check the selected runtime version.", text)
        self.assertIn("General review", text)

    def test_reference_evidence(self):
        import checks
        before, after = Path("before"), Path("after")
        for root in (before, after):
            root.mkdir()
            (root / "README.md").write_text("[setup](setup.md#install)\n[old](absent.md)\n")
        (before / "setup.md").write_text("# Install\n")
        (after / "setup.md").write_text("# Deployment\n")
        problems = list(checks.evidence(before, after, []))
        self.assertEqual([p["line"] for p in problems], [1])
        (after / "setup.md").rename(after / "moved.md")
        self.assertEqual(list(checks.evidence(before, after, [])), problems)
        existing = "- uses: example/old@v3\n"
        proposed = existing * 2 + "- uses: ./local\n- uses: example/action@v2\n- uses: example/action@" + HEAD
        with patch("checks.upstream", return_value={HEAD}):
            self.assertEqual([x["result"] for x in checks.actions("ci.yml", existing, proposed)],
                             ["unpinned", "unpinned", "confirmed"])

    def test_fmt_is_sha_specific(self):
        check = dict(name="Terraform fmt", app=dict(slug="github-actions"), conclusion="failure",
                     head_sha=HEAD, id=7)
        with patch("collect.subprocess.check_output", return_value=json.dumps([dict(check_runs=[check])]).encode()):
            self.assertEqual(collect.fmt_status(HEAD), "Failed")
            self.assertEqual(collect.fmt_status(TOOL), "Not run")

    def test_workflow_boundary(self):
        workflow = Path(collect.__file__).resolve().parents[1] / "workflows/pr-review.yml"
        review_job, publish_job = workflow.read_text().split("\n  publish:")
        self.assertNotIn(": write", review_job)
        self.assertNotIn("PR_REVIEW_API_KEY", publish_job)
        self.assertIn("pull-requests: write", publish_job)
        for job in (review_job, publish_job):
            before, after = job.split("uses: actions/checkout")
            self.assertIn("head.repo.full_name == github.repository", before)
            self.assertIn("base.ref == 'main'", before)
            self.assertIn("ref: ${{ github.sha }}", after)
            self.assertNotIn("ref: ${{ github.event", after)
        self.assertNotIn("setup-terraform", review_job)

    def test_end_to_end(self):
        def git(*args):
            return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL).decode().strip()
        git("init", "-q")
        git("config", "user.name", "Fixture")
        git("config", "user.email", "fixture" + "@example.org")
        Path("main.tf").write_text("old\n")
        git("add", "main.tf")
        git("commit", "-qm", "base")
        tool = git("rev-parse", "HEAD")
        Path("main.tf").write_text("updated\n")
        git("commit", "-qam", "head")
        head = git("rev-parse", "HEAD")
        git("update-ref", "refs/review/pr", head)
        git("checkout", "--detach", tool)
        event = dict(EVENT, head=dict(EVENT["head"], sha=head))
        Path("event.json").write_text(json.dumps(dict(pull_request=event)))
        os.environ.update(HEAD_SHA=head, GITHUB_SHA=tool)
        with patch("collect.fmt_status", return_value="Not run"):
            with patch.dict(os.environ, HEAD_SHA=TOOL), self.assertRaises(SystemExit):
                collect.main()
            self.assertIn("stale=true", Path("step-output").read_text())
            collect.main()
        self.report["findings"] = [dict(finding(), line=1)]
        responses = [b"One issue\nREVIEW_COMPLETE", json.dumps(self.report).encode()]
        with patch("review.invoke", side_effect=[subprocess.CompletedProcess([], 0, x) for x in responses]):
            review.main()
        verify.verify()
        payload = json.loads((verify.OUT / "result.json").read_bytes())
        with patch("post.api", side_effect=[dict(tree=dict(sha=TREE)), [[]], event, dict(id=23)]) as api:
            status, _, _, summary = post.publish(payload)
        self.assertEqual(status, "reviewed")
        self.assertEqual(summary["verdict"], "Blockers found")
        self.assertIn((verify.OUT / "comment.md").read_text(), api.call_args.kwargs["body"])
