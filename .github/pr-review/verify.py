"""Validate model data, derive the public comment and prepare the publisher handoff."""
import json
import os
import re
import sys
from pathlib import Path

from collect import BUNDLE, HUNK
from policy import load, LEVELS
from scan import required, scan

MARKER = "<!-- pr-review-automation -->"
OUT = Path(".review/out")
GENERAL = {"regression": "blocker", "correctness": "suggestion", "prior-art": "suggestion",
           "consequence": "suggestion", "style": "nit"}
TEXT = ("title", "trigger", "reasoning", "fix")
# Model prose stays on one line, without active Markdown, mentions or verdicts.
UNSAFE = re.compile(r"[\x00-\x1f<>@\u2028\u2029\u202a-\u202e\u2066-\u2069]|!\[|\]\(|https?://|"
                    r"\b(?:approve[d]?|recommendation|blockers found|review incomplete|no blocking findings detected|no blockers)\b", re.I)


def require(ok):
    if not ok:
        raise ValueError("invalid review contract")


def prose(value):
    require(isinstance(value, str) and value.strip() and len(value) <= 1000 and not UNSAFE.search(value))
    return re.sub(r"([\\`*_\[\]~])", r"\\\1", value)


def locations(meta, patch):
    """Index only changed lines in the supplied hunks, including old-side deletions."""
    offset, valid = 0, set()
    for item in meta["files"]:
        end = offset + item["included_bytes"]
        chunk = patch[offset:end]
        offset = end
        if not chunk:
            continue
        require(chunk.startswith(b"diff --git ") and HUNK.search(chunk))
        old = new = None
        for line in chunk.split(b"\n"):
            match = HUNK.match(line)
            if match:
                old, new = map(int, match.groups())
            elif old is not None:
                if line.startswith(b"-"):
                    valid.add((item["file"], "old", old))
                    old += 1
                elif line.startswith(b"+"):
                    valid.add((item["file"], "new", new))
                    new += 1
                elif line.startswith(b" "):
                    old += 1
                    new += 1
    require(offset == len(patch))
    return valid


def evaluate(report, scope, valid=None):
    """Both jobs enforce the same schema and rule states. No model-supplied verdict."""
    rules = load()
    require(set(scope) == {"head", "tool", "pr", "fmt", "behind", "files",
                           "omitted_bytes", "omitted_files", "mode"})
    require(set(report) == {"findings", "validation"})
    findings, validation = report["findings"], report["validation"]
    require(isinstance(findings, list) and isinstance(validation, dict))
    require(set(validation) == {"modules", "gaps", "uncovered", "notes", "mode"})
    require(validation["mode"] == scope["mode"] in ("builtin", "fallback"))
    modules = sorted({m for m, _, _ in rules.values()})
    require(sorted(validation["modules"]) == modules)
    for key in ("gaps", "uncovered", "notes"):
        require(isinstance(validation[key], list))
        for note in validation[key]:
            prose(note)
    require(type(scope["files"]) is int and scope["files"] > 0)
    require(type(scope["omitted_files"]) is int and 0 <= scope["omitted_files"] <= scope["files"])
    require(type(scope["omitted_bytes"]) is int and scope["omitted_bytes"] >= 0)
    require(bool(scope["omitted_bytes"]) == bool(scope["omitted_files"]))
    require(scope["fmt"] in ("Passed", "Failed", "Not run"))
    require(scope["head"] == os.environ["HEAD_SHA"] and scope["tool"] == os.environ["GITHUB_SHA"])
    require(scope["pr"] == os.environ["PR"])
    kept, seen = [], set()
    groups = {level: [] for level in LEVELS}
    for item in findings:
        require(set(item) == {"rule", "level", "source", "file", "side", "line", "verified",
                              "how_to_verify", *TEXT})
        rule = item["rule"]
        require(item["source"] in (scope["mode"], "module", "both"))
        if rule in rules:
            _, state, level = rules[rule]
            if state == "paused":
                continue
            require(level != "validation")
        else:
            state, level = "active", GENERAL[rule]
        require(item["level"] == level and type(item["verified"]) is bool)
        require(item["side"] in ("old", "new") and type(item["line"]) is int and item["line"] > 0)
        require(re.fullmatch(r"[\w./ +()-]+", item["file"]) and ".." not in item["file"].split("/")
                and not item["file"].startswith("/"))
        anchor = (item["file"], item["side"], item["line"])
        require(valid is None or anchor in valid)
        require((rule, anchor) not in seen)
        seen.add((rule, anchor))
        for key in TEXT:
            prose(item[key])
        if item["verified"]:
            require(item["how_to_verify"] == "")
        else:
            prose(item["how_to_verify"])
            require(level != "blocker")
        kept.append(item)
        if state == "active":
            groups[level].append(item)
    report["findings"] = kept  # Never hand paused findings to the publisher.
    counts = {level: len(group) for level, group in groups.items()}
    partial = bool(scope["omitted_bytes"] or validation["gaps"] or validation["uncovered"]
                   or scope["mode"] == "fallback" or any(not f["verified"] for group in groups.values() for f in group))
    verdict = ("Blockers found" if counts["blocker"] else "Review incomplete" if partial
               else "No blocking findings detected")
    lines = [MARKER, "", verdict + ".", ""]
    for level, heading in zip(LEVELS, ("Blockers", "Suggestions", "Nits")):
        group = groups[level]
        if group:
            lines.extend(["## " + heading, ""])
        for n, f in enumerate(group, 1):
            prefix = "-" if level == "nit" else f"{n}."
            label = ("General review · " if f["rule"] in GENERAL else "") + f["rule"]
            lines.append(f"{prefix} **{prose(f['title'])}** ({label}) "
                         f"`{f['file']}:{f['line']}` ({f['side']} side)")
            lines.append(f"   {prose(f['trigger'])} {prose(f['reasoning'])}")
            if not f["verified"]:
                lines.append("   Unverified. " + prose(f["how_to_verify"]))
            lines.extend(["   " + prose(f["fix"]), ""])
    lines += ["## Validation", "", "- Coverage " + ("incomplete" if partial else "complete")
              + f". Changed files — {scope['files']}.",
              "- " + ("Built-in review used." if scope["mode"] == "builtin" else "Short fallback review used."),
              "- Modules checked for applicability — " + ", ".join(modules),
              "- Terraform fmt — " + scope["fmt"] + " (excludes k8s-inference/terraform.tfvars.example)."]
    if scope["omitted_bytes"]:
        lines.append(f"- Verify {scope['omitted_files']} files with {scope['omitted_bytes']} omitted bytes.")
    if scope["behind"]:
        require(re.fullmatch(r"\d{4}-\d\d-\d\d to \d{4}-\d\d-\d\d", scope["behind"]))
        lines.append("- Base far behind — " + scope["behind"])
    for key in ("gaps", "uncovered", "notes"):
        lines.extend("- " + prose(note) for note in validation[key])
    for f in kept:
        if f["rule"] in rules and rules[f["rule"]][1] == "advisory":
            lines.append(f"- Advisory ({f['rule']}) `{f['file']}:{f['line']}` {prose(f['reasoning'])} "
                         + prose(f["fix"]) + ("" if f["verified"] else " Unverified. " + prose(f["how_to_verify"])))
    action = ("Resolve the blockers before merging." if counts["blocker"] else
              "Review the gaps manually." if partial else "Consider the suggestions." if counts["suggestion"]
              else "A maintainer decides whether to merge.")
    comment = "\n".join(lines + ["", action, ""])
    require(len(comment) <= 60000)
    summary = dict(verdict=verdict, findings=counts, coverage="partial" if partial else "complete",
                   mode=scope["mode"], files=scope["files"], omitted_files=scope["omitted_files"],
                   omitted_bytes=scope["omitted_bytes"])
    return comment, summary


def verify():
    meta = json.loads(required(BUNDLE / "pr.json"))
    age = json.loads(required(BUNDLE / "base-age.json"))
    mode = required(BUNDLE / "mode").decode().strip()
    if mode == "builtin":
        builtin = required(BUNDLE / "builtin-review.md")
        require(builtin.strip().endswith(b"\nREVIEW_COMPLETE"))
        scan(builtin, output=True, gateway=True)
    report = json.loads(required(OUT / "findings.json"))
    files = meta["files"]
    require(len({item["file"] for item in files}) == len(files))
    for item in files:
        require(all(type(item[k]) is int and item[k] >= 0 for k in ("included_bytes", "omitted_bytes", "bytes")))
        require(item["included_bytes"] + item["omitted_bytes"] == item["bytes"] > 0)
    require(sum(f["omitted_bytes"] for f in files) == meta["omitted_bytes"])
    require(meta["diff_truncated"] is bool(meta["omitted_bytes"]))
    valid = locations(meta, required(BUNDLE / "diff.patch"))
    scope = dict(pr=os.environ["PR"], head=meta["head_sha"], tool=meta["tool_sha"], mode=mode,
                 fmt=meta["fmt"], files=len(files), omitted_bytes=meta["omitted_bytes"],
                 omitted_files=sum(bool(f["omitted_bytes"]) for f in files),
                 behind=age["merge_base_date"] + " to " + age["base_tip_date"] if age["far_behind"] else "")
    comment, _ = evaluate(report, scope, valid)
    target = OUT / "comment.md"
    if target.exists():
        require(required(target) == comment.encode())
    payload = json.dumps(dict(scope=scope, report=report), ensure_ascii=False).encode()
    require(len(payload) < 80000)
    scan(payload + b"\n" + comment.encode(), output=True, gateway=True)
    target.write_text(comment)
    (OUT / "result.json").write_bytes(payload)
    print("review verified")


if __name__ == "__main__":
    try:
        verify()
    except Exception:
        sys.exit("review verification failed")
