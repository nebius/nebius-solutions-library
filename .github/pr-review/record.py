"""Persist only trusted status codes, identifiers and aggregate measurements."""
import datetime
import json
import os
from pathlib import Path


def main():
    env = os.environ
    status = env.get("RUN_STATUS") or "failed"
    stage = env["RUN_STAGE"]
    summary = json.loads(env.get("SUMMARY") or "{}")
    if status == "reviewed" and not summary:
        raise ValueError("verified summary required")
    if stage == "verify" and Path(".review/bundle/mode").is_file():
        mode = Path(".review/bundle/mode").read_text().strip()
        if mode in ("builtin", "fallback"):
            summary["mode"] = mode
    record = dict(repo=env["REPO"], pr=int(env["PR"]), commit=env["HEAD_SHA"], tool_sha=env["GITHUB_SHA"],
                  status=status, stage=stage, reason=env.get("RUN_REASON") or stage + "_failed",
                  comment_id=int(env["COMMENT_ID"]) if env.get("COMMENT_ID") else None,
                  run_url=f'{env["GITHUB_SERVER_URL"]}/{env["REPO"]}/actions/runs/{env["GITHUB_RUN_ID"]}',
                  recorded_at=datetime.datetime.now(datetime.timezone.utc).isoformat(), **summary)
    Path(".review").mkdir(exist_ok=True)
    Path(".review/record.json").write_text(json.dumps(record, indent=2))
    print(json.dumps(record))


if __name__ == "__main__":
    main()
