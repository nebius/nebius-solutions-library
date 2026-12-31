"""Build the review bundle exclusively from event metadata and immutable Git objects."""
import datetime
import json
import os
import re
import subprocess
import sys
from pathlib import Path

from checks import evidence
from gate import SETTINGS, read_settings, exclusion
from scan import scan

BUNDLE = Path(".review/bundle")
HUNK = re.compile(rb"^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@", re.M)


def git(*args):
    return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL)


def rev(*args):
    return git(*args).decode().strip()


def snapshot(commit, dest):
    # Materialize ordinary blobs as inert data. No checkout filters, symlinks,
    # executable bits or Git metadata from the proposed revision.
    dest.mkdir()
    with subprocess.Popen(["git", "cat-file", "--batch"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as blobs:
        for item in git("ls-tree", "-rz", commit).split(b"\0"):
            if not item:
                continue
            info, name = item.split(b"\t", 1)
            mode, kind, oid = info.split()
            path = Path(name.decode())
            if path.is_absolute() or ".." in path.parts or kind != b"blob":
                raise ValueError("unsupported tree")
            if mode not in (b"100644", b"100755"):
                continue
            target = dest / path
            target.parent.mkdir(parents=True, exist_ok=True)
            blobs.stdin.write(oid + b"\n")
            blobs.stdin.flush()
            actual, kind, size = blobs.stdout.readline().split()
            if actual != oid or kind != b"blob":
                raise ValueError("invalid blob")
            target.write_bytes(blobs.stdout.read(int(size)))
            if blobs.stdout.read(1) != b"\n":
                raise ValueError("incomplete blob")
    if blobs.returncode:
        raise ValueError("snapshot failed")


def excerpt(patch, budget):
    """Keep only complete hunks with their file header, measured in bytes."""
    starts = [m.start() for m in HUNK.finditer(patch)]
    if not starts:
        return b""
    end = max((pos for pos in starts[1:] + [len(patch)] if pos <= budget), default=0)
    return patch[:end]


def changes(base, head, cap):
    names = git("diff", "--no-renames", "--name-only", "-z", base, head, "--").split(b"\0")[:-1]
    if not names:
        raise ValueError("missing diff")
    manifest, patches = [], []
    for name in names:
        path = name.decode()
        if any(ord(c) < 32 for c in path):
            raise ValueError("unsupported path")
        patch = git("--literal-pathspecs", "diff", "--no-renames", "--no-ext-diff",
                    "--no-textconv", base, head, "--", path)
        if not patch:
            raise ValueError("missing file diff")
        # Include binary blobs and complete changed files even if Git hides text.
        raw = [patch]
        for commit in (base, head):
            if b" blob " in git("--literal-pathspecs", "ls-tree", "-z", commit, "--", path).split(b"\t", 1)[0]:
                raw.append(git("cat-file", "blob", f"{commit}:{path}"))
        scan(b"\n".join(raw))
        part = excerpt(patch, cap)
        if b"\0" in patch:
            part = b""
        part.decode("utf-8")
        cap -= len(part)
        manifest.append(dict(file=path, bytes=len(patch), omitted_bytes=len(patch)-len(part),
                             included_bytes=len(part)))
        patches.append(part)
    return manifest, b"".join(patches)


def fmt_status(head):
    try:
        data = subprocess.check_output(
            ["gh", "api", "--paginate", "--slurp",
             f"repos/{os.environ['REPO']}/commits/{head}/check-runs?per_page=100"],
            stderr=subprocess.DEVNULL)
        runs = [r for page in json.loads(data) for r in page["check_runs"]
                if r["name"] == "Terraform fmt" and r["head_sha"] == head
                and r["app"]["slug"] == "github-actions"]
        result = max(runs, key=lambda r: r["id"])["conclusion"]
        return {"success": "Passed", "failure": "Failed"}.get(result, "Not run")
    except (ValueError, TypeError, KeyError, OSError, subprocess.CalledProcessError):
        return "Not run"


def main():
    settings = read_settings(SETTINGS)
    head, tool = os.environ["HEAD_SHA"], os.environ["GITHUB_SHA"]
    if rev("rev-parse", "HEAD") != tool:
        sys.exit("tool revision mismatch")
    if rev("rev-parse", "refs/review/pr") != head:
        if os.getenv("GITHUB_OUTPUT"):
            with open(os.environ["GITHUB_OUTPUT"], "a") as fh:
                print("stale=true", file=fh)
        sys.exit("revision mismatch")
    pr = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes())["pull_request"]
    if exclusion(pr, os.environ["REPO"], head):
        sys.exit("ineligible revision")
    base = rev("merge-base", tool, head)
    BUNDLE.mkdir(parents=True)
    files, patch = changes(base, head, settings["diff_size_cap"])
    omitted = sum(f["omitted_bytes"] for f in files)
    meta = dict(head_sha=head, tool_sha=tool, base_ref="main", title=pr["title"], body=pr["body"],
                files=files, omitted_bytes=omitted, diff_truncated=bool(omitted), fmt=fmt_status(head))
    (BUNDLE / "diff.patch").write_bytes(patch)
    dates = [datetime.date.fromisoformat(rev("log", "-1", "--format=%cs", c)) for c in (base, tool)]
    days = (dates[1] - dates[0]).days
    behind = int(rev("rev-list", "--count", f"{base}..{tool}"))
    age = dict(merge_base=base, merge_base_date=str(dates[0]), base_tip_date=str(dates[1]),
               commits_behind=behind, days_behind=days,
               far_behind=behind > settings["far_behind_commits"] or days > settings["far_behind_days"])
    (BUNDLE / "base-age.json").write_text(json.dumps(age))
    snapshot(base, Path(".review/mergebase"))
    snapshot(head, Path(".review/proposed"))
    meta["checks"] = list(evidence(Path(".review/mergebase"), Path(".review/proposed"), files))
    encoded = json.dumps(meta, ensure_ascii=False).encode()
    scan(encoded)
    (BUNDLE / "pr.json").write_bytes(encoded)
    print(f"Files scanned — {len(files)}. Included {len(patch)} bytes. Omitted {omitted} bytes.")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.exit("collection or full scan failed")
