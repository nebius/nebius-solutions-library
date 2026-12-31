"""Revalidate the handoff and eligibility. This is the only GitHub write path."""
import json
import os
import re
import subprocess
import sys

from gate import exclusion
from scan import required, scan
from verify import MARKER, evaluate, require

FOOTER = re.compile(r"<!-- pr-review-automation-run commit=[0-9a-f]{40} tree=([0-9a-f]{40}) -->\s*\Z")


def api(path, *options, body=None):
    args = ["gh", "api", path, *options]
    if body is not None:
        args.extend(["--input", "-"])
    return json.loads(subprocess.check_output(args, stderr=subprocess.DEVNULL,
                      input=json.dumps({"body": body}).encode() if body is not None else None))


def publish(result):
    require(not os.getenv("PRACTICE"))
    comment, summary = evaluate(result["report"], result["scope"])
    scan(comment.encode(), output=True)
    repo, pr, head = os.environ["REPO"], os.environ["PR"], os.environ["HEAD_SHA"]
    root = f"repos/{repo}"
    tree = api(f"{root}/git/commits/{head}")["tree"]["sha"]
    require(re.fullmatch("[0-9a-f]{40}", tree))
    comments = f"{root}/issues/{pr}/comments"
    latest = None
    for page in api(comments, "--paginate", "--slurp"):
        for item in page:
            if item["user"]["login"] == "github-actions[bot]" and item["body"].startswith(MARKER):
                latest = item
    match = latest and FOOTER.search(latest["body"])
    body = (comment + f"\nReviewed commit {head[:7]}\n"
            f"<!-- pr-review-automation-run commit={head} tree={tree} -->\n")
    # Last network read, after paginating comments. GitHub has no conditional issue-comment write.
    reason = exclusion(api(f"{root}/pulls/{pr}"), repo, head)
    if reason:
        return "stale", reason, None, summary
    if match and match[1] == tree:
        response = api(f"{root}/issues/comments/{int(latest['id'])}", "-X", "PATCH", body=body)
    else:
        response = api(comments, "-X", "POST", body=body)
    return "reviewed", "published", int(response["id"]), summary


if __name__ == "__main__":
    try:
        status, reason, comment_id, summary = publish(json.loads(required(".review/result.json")))
        with open(os.environ["GITHUB_OUTPUT"], "a") as fh:
            print(f"status={status}\nreason={reason}\ncomment_id={comment_id or ''}", file=fh)
            print("summary=" + json.dumps(summary), file=fh)
        print(status)
    except Exception:
        sys.exit("publisher failed")
