import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import publish_review as review


class PatchReviewTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.report = Path(directory.name) / "report"
        self.header = {"number": 15, "base": "soperator-release-5.0", "bypass": False}
        self.findings = [{"message": "Verify GPU driver compatibility", "digest": "a" * 64}]
        self.pr = {
            "number": 15, "state": "open", "base": {"ref": self.header["base"]}, "labels": [],
            "head": {"repo": {"id": 127}, "ref": "my-fix", "sha": "first"},
        }
        self.event = {"number": 15, "pull_request": self.pr}
        self.threads = []
        self.writes = []
        self.next_id = 5_000_000_000

    def api(self, endpoint, *args, payload=None):
        if endpoint == "graphql":
            self.assertIn(f"query={review.THREADS}", args)
            self.assertIn("fullDatabaseId", review.THREADS)
            return [{"data": {"repository": {"pullRequest": {"reviewThreads": {"nodes": self.threads}}}}}]
        if endpoint.endswith("/files?per_page=100"):
            return [[{"filename": "README.md"}], [{"filename": "soperator/installations/example/variables.tf"}]]
        if endpoint.endswith("/comments"):
            self.assertEqual(endpoint, "repos/example/recipes/pulls/15/comments")
            self.assertEqual(payload["subject_type"], "file")
            self.assertEqual(payload["commit_id"], self.pr["head"]["sha"])
            self.assertTrue(payload["path"].startswith("soperator/"))
            author = {"__typename": "Bot", "login": "github-actions"}
            self.next_id += 1
            self.writes.append(("POST", self.next_id))
            comment = {"fullDatabaseId": str(self.next_id), "author": author, "body": payload["body"]}
            self.threads.append({
                "isResolved": False, "resolvedBy": None,
                "comments": {"totalCount": 1, "nodes": [comment]},
            })
            return
        if endpoint.startswith("repos/example/recipes/pulls/comments/"):
            comment_id = endpoint.rsplit("/", 1)[1]
            thread = next(t for t in self.threads if t["comments"]["nodes"][0]["fullDatabaseId"] == comment_id)
            self.assertEqual(args[0], "--method")
            self.writes.append((args[1], int(comment_id)))
            if args[1] == "PATCH":
                self.assertFalse(thread["isResolved"])
                self.assertEqual(set(payload), {"body"})
                thread["comments"]["nodes"][0]["body"] = payload["body"]
            else:
                self.assertEqual(args[1], "DELETE")
                self.assertEqual(thread["comments"]["totalCount"], 1)
                self.threads.remove(thread)
            return
        self.assertEqual(endpoint, "repos/example/recipes/pulls/15")
        return self.pr

    def publish(self):
        self.report.write_text("\n".join(map(json.dumps, [self.header, *self.findings])))
        with patch.object(review, "api", self.api):
            review.publish("example/recipes", self.event, self.report)

    def test_updates_the_same_comment_when_findings_grow_change_or_shrink(self):
        self.publish()
        comment = self.threads[0]["comments"]["nodes"][0]
        original = comment["body"]
        self.findings.append({"message": "Verify input type", "digest": "b" * 64})
        self.pr["head"]["sha"] = "second"
        self.publish()
        self.assertEqual(len(self.threads), 1)
        self.assertIn("Verify GPU driver compatibility", comment["body"])
        self.assertIn("Verify input type", comment["body"])
        expanded = comment["body"]
        self.findings[1]["digest"] = "c" * 64
        self.publish()
        self.assertNotEqual(expanded, comment["body"])
        self.findings.pop()
        self.publish()
        self.assertEqual(comment["body"], original)
        self.assertEqual(self.writes, [("POST", 5_000_000_001)] + [("PATCH", 5_000_000_001)] * 3)

    def test_one_thread_preserves_resolution_until_the_underlying_change_differs(self):
        self.findings.append({"message": "Verify complex Terraform input type", "digest": "b" * 64})
        self.publish()
        self.findings.reverse()
        self.publish()
        self.assertEqual(len(self.threads), 1)
        self.threads[0].update(isResolved=True, resolvedBy={"login": "reviewer"})
        original = self.threads[0]["comments"]["nodes"][0]["body"]
        self.pr["head"]["sha"] = "unrelated-push"
        self.publish()
        self.assertEqual(self.writes, [("POST", 5_000_000_001)])
        self.findings[0]["digest"] = "c" * 64
        self.publish()
        self.assertEqual(len(self.threads), 2)
        self.assertEqual(self.threads[0]["comments"]["nodes"][0]["body"], original)
        self.assertFalse(self.threads[1]["isResolved"])
        self.assertEqual(self.writes[-1], ("POST", 5_000_000_002))

    def test_return_to_acknowledged_set_retires_only_the_extra_comment(self):
        self.publish()
        self.threads[0].update(isResolved=True, resolvedBy={"login": "reviewer"})
        self.findings.append({"message": "Verify input type", "digest": "b" * 64})
        self.publish()
        self.assertEqual(len(self.threads), 2)
        self.findings.pop()
        self.publish()
        self.assertEqual(self.writes[-1], ("DELETE", 5_000_000_002))
        self.assertEqual(len(self.threads), 1)
        self.assertTrue(self.threads[0]["isResolved"])

    def test_clean_run_removes_unanswered_bot_comments_only_once(self):
        self.publish()
        self.threads[0].update(isResolved=True, resolvedBy={"login": "reviewer"})
        self.findings.append({"message": "Verify input type", "digest": "b" * 64})
        self.publish()
        self.findings.clear()
        self.publish()
        self.publish()
        self.assertFalse(self.threads)
        self.assertEqual(self.writes[2:], [("DELETE", 5_000_000_001), ("DELETE", 5_000_000_002)])

    def test_bypass_retires_the_warning_and_removing_it_requires_review_again(self):
        self.publish()
        self.header["bypass"] = True
        self.pr["labels"] = [{"name": "skip-patch-validation"}]
        self.publish()
        self.assertFalse(self.threads)
        self.assertEqual(self.writes[-1], ("DELETE", 5_000_000_001))
        self.header["bypass"] = False
        self.pr["labels"] = []
        self.publish()
        self.assertEqual(len(self.threads), 1)
        self.assertEqual(self.writes[-1], ("POST", 5_000_000_002))

    def test_preserves_discussion_on_edit_and_cleanup(self):
        self.publish()
        self.threads[0]["comments"]["totalCount"] = 2
        self.findings[0]["digest"] = "d" * 64
        self.publish()
        self.assertEqual(self.writes[-1], ("PATCH", 5_000_000_001))
        self.findings.clear()
        self.publish()
        self.assertEqual(len(self.threads), 1)
        self.assertEqual(self.threads[0]["comments"]["totalCount"], 2)
        self.assertEqual(len(self.writes), 2)

    def test_ignores_marker_in_another_authors_comment(self):
        self.publish()
        self.threads[0]["comments"]["nodes"][0]["author"] = {"__typename": "User", "login": "reviewer"}
        self.publish()
        self.assertEqual(len(self.threads), 2)
        self.findings.clear()
        self.publish()
        self.assertEqual(len(self.threads), 1)
        self.assertEqual(self.writes[-1], ("DELETE", 5_000_000_002))

    def test_empty_delete_response_is_valid(self):
        with patch.object(review.subprocess, "run") as run:
            run.return_value.stdout = ""
            self.assertIsNone(review.api("repos/example/recipes/pulls/comments/5000000001", "--method", "DELETE"))

    def test_fork_review_must_match_current_head_and_label(self):
        run = {"head_repository": {"id": 127}, "head_branch": "my-fix", "head_sha": "first"}
        self.event = {"workflow_run": run}
        for key, value in (("head_sha", "older"), ("head_branch", "other"), ("head_repository", {"id": 49})):
            self.event["workflow_run"] = {**run, key: value}
            self.publish()
        self.event["workflow_run"] = run
        self.pr["labels"] = [{"name": "skip-patch-validation"}]
        self.publish()
        self.assertFalse(self.threads)
        self.pr["labels"] = []
        self.publish()
        self.assertEqual(len(self.threads), 1)


if __name__ == "__main__":
    unittest.main()
