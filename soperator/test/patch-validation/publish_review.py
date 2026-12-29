"""Publish a single resolvable file conversation for a recipe's outstanding warnings."""

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys


THREADS = """
query($owner: String!, $repo: String!, $number: Int!, $endCursor: String) {
  repository(owner: $owner, name: $repo) {
    pullRequest(number: $number) {
      reviewThreads(first: 100, after: $endCursor) {
        pageInfo { hasNextPage endCursor }
        nodes {
          isResolved resolvedBy { login }
          comments(first: 1) {
            totalCount
            nodes { fullDatabaseId author { __typename login } body }
          }
        }
      }
    }
  }
}
"""
BOT_NAMES = {"github-actions", "github-actions[bot]"}
MARKER = re.compile(r"<!-- soperator-patch-review:([0-9a-f]{64}) -->")


def api(endpoint, *args, payload=None):
    command = ["gh", "api", endpoint, *args]
    if payload is not None:
        command.extend(["--input", "-"])
    result = subprocess.run(
        command, input=json.dumps(payload) if payload is not None else None,
        stdout=subprocess.PIPE, text=True, check=True,
    )
    # Deleting a review comment returns HTTP 204 with no body.
    if result.stdout.strip():
        return json.loads(result.stdout)


def review_threads(repository, number):
    owner, repo = repository.split("/")
    pages = api(
        "graphql", "--paginate", "--slurp", "-f", f"query={THREADS}",
        "-f", f"owner={owner}", "-f", f"repo={repo}", "-F", f"number={number}",
    )
    for page in pages:
        threads = page["data"]["repository"]["pullRequest"]["reviewThreads"]
        for thread in threads["nodes"]:
            comments = thread["comments"]
            if not comments["nodes"]:
                continue
            first = comments["nodes"][0]
            author = first["author"] or {}
            marker = MARKER.match(first["body"])
            if marker and author.get("__typename") == "Bot" and author.get("login") in BOT_NAMES:
                yield marker[1], thread


def current_pr(event, pr, header):
    if pr["state"] != "open" or pr["base"]["ref"] != header["base"]:
        return False
    if not re.fullmatch(r"soperator-release-(?:[5-9]|[1-9][0-9]+)\.[0-9]+", header["base"]):
        return False
    bypass = any(label["name"] == "skip-patch-validation" for label in pr["labels"])
    if bypass != header["bypass"]:
        return False
    head = pr["head"]
    if "workflow_run" in event:
        run = event["workflow_run"]
        return (
            run["head_sha"] == head["sha"] and run["head_branch"] == head["ref"]
            and run["head_repository"]["id"] == head["repo"]["id"]
        )
    return event["number"] == pr["number"] and event["pull_request"]["head"]["sha"] == head["sha"]


def review_path(endpoint):
    pages = api(f"{endpoint}/files?per_page=100", "--paginate", "--slurp")
    paths = [file["filename"] for page in pages for file in page if file["filename"].startswith("soperator/")]
    if not paths:
        raise ValueError("no changed Soperator file for the review")
    return next((path for path in paths if path.endswith((".tf", ".tfvars", ".tftpl"))), paths[0])


def review_body(findings):
    # A fork can supply arbitrary text. Keep it inside code spans and out of links and mentions.
    items = sorted({(row["message"], row["digest"]) for row in findings})
    digest = hashlib.sha256(json.dumps(items).encode()).hexdigest()
    lines = [
        f"<!-- soperator-patch-review:{digest} -->",
        "### Soperator patch compatibility",
        "Verify backward compatibility for the following changes, then click **Resolve conversation**.",
        "",
    ]
    for message, _ in items:
        text = " ".join(message.split()).replace("`", "'")
        lines.append(f"- `{text}`")
    return digest, "\n".join(lines)


def comment_endpoint(repository, thread):
    comment = thread["comments"]["nodes"][0]
    return f"repos/{repository}/pulls/comments/{int(comment['fullDatabaseId'])}"


def delete_if_unanswered(repository, thread):
    if thread["comments"]["totalCount"] == 1:
        api(comment_endpoint(repository, thread), "--method", "DELETE")


def publish(repository, event, report):
    with report.open() as stream:
        header = json.loads(next(stream))
        findings = [json.loads(line) for line in stream]
    number = header["number"]
    if type(number) is not int or number < 1:
        raise ValueError("invalid pull request number")
    endpoint = f"repos/{repository}/pulls/{number}"
    pr = api(endpoint)
    if not current_pr(event, pr, header):
        print("Skipping superseded patch review.")
        return

    threads = list(review_threads(repository, number))
    if header["bypass"] or not findings:
        for _, thread in threads:
            # A bypass skips the comparison, so keep any previous acknowledgements.
            if not header["bypass"] or not thread["isResolved"]:
                delete_if_unanswered(repository, thread)
        return

    digest, body = review_body(findings)
    covered = False
    pending = []
    for previous, thread in threads:
        if thread["isResolved"]:
            # A human resolution acknowledges this exact set of changes across reruns.
            resolver = (thread["resolvedBy"] or {}).get("login")
            if previous == digest and resolver and resolver not in BOT_NAMES:
                covered = True
        elif previous == digest:
            covered = True
        else:
            pending.append(thread)

    if not covered:
        if pending:
            api(comment_endpoint(repository, pending.pop()), "--method", "PATCH", payload={"body": body})
        else:
            api(f"{endpoint}/comments", payload={
                "body": body, "commit_id": pr["head"]["sha"],
                "path": review_path(endpoint), "subject_type": "file",
            })

    # A push can restore a previously acknowledged set or leave older threads behind.
    for thread in pending:
        delete_if_unanswered(repository, thread)


if __name__ == "__main__":
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    publish(os.environ["GITHUB_REPOSITORY"], event, Path(sys.argv[1]))
