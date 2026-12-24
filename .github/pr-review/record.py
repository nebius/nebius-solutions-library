#!/usr/bin/env python3
"""Record the run outside the comment: the PR, the commit reviewed, whether it was skipped
and why, and the verdict. Writes .review/record.json and the job summary. Never posts.
"""
import datetime
import json
import os
import sys


def main():
    status = os.environ.get("RUN_STATUS", "failed")  # reviewed | skipped | failed
    reason = os.environ.get("RUN_REASON", "")
    verdict = "none"
    counts = {"blocker": 0, "suggestion": 0, "nit": 0}
    try:
        with open(".review/out/findings.json", encoding="utf-8") as fh:
            for f in json.load(fh).get("findings", []):
                if f.get("level") in counts:
                    counts[f["level"]] += 1
        if status == "reviewed":
            verdict = ("request changes" if counts["blocker"] else
                       "leave comments" if counts["suggestion"] else "approve")
    except (OSError, ValueError):
        pass
    builtin = "ran" if os.path.isfile(".review/bundle/builtin-review.md") and os.path.getsize(".review/bundle/builtin-review.md") > 0 else "did not run"
    record = {
        "repo": os.environ.get("REPO", ""),
        "pr": os.environ.get("PR", ""),
        "commit": os.environ.get("HEAD_SHA", ""),
        "status": status,
        "skipped": status == "skipped",
        "reason": reason,
        "verdict": verdict,
        "findings": counts,
        "builtin_review": builtin,
        "run_url": "%s/%s/actions/runs/%s" % (os.environ.get("GITHUB_SERVER_URL", ""),
                                              os.environ.get("REPO", ""), os.environ.get("GITHUB_RUN_ID", "")),
        "recorded_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    }
    os.makedirs(".review", exist_ok=True)
    with open(".review/record.json", "w", encoding="utf-8") as fh:
        json.dump(record, fh, indent=2)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as fh:
            fh.write("### PR review run\n\n```json\n%s\n```\n" % json.dumps(record, indent=2))
    print(json.dumps(record))


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print("record failed: %s" % exc, file=sys.stderr)
        sys.exit(1)
