#!/usr/bin/env python3
"""Step 1: decide whether to review this pull request or skip it.

Reads the event and the settings file (both from trusted places: the event from
GitHub, the settings from the base branch checkout). Writes decision=review|skip and
reason=... to $GITHUB_OUTPUT. Uses no AI and no network.
"""
import json
import os
import sys

SETTINGS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "settings.yml")


def read_settings(path):
    """A tiny reader for the flat settings file: lists under a key, and integers."""
    data, key = {}, None
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            if line.startswith(" ") or line.startswith("-"):
                item = line.strip()
                if item.startswith("-") and key is not None:
                    data.setdefault(key, []).append(item[1:].strip().strip("'\""))
                continue
            name, _, value = line.partition(":")
            key = name.strip()
            value = value.strip()
            if value == "":
                data[key] = []
            else:
                data[key] = int(value) if value.isdigit() else value.strip("'\"")
                key = None
    return data


def out(decision, reason):
    path = os.environ.get("GITHUB_OUTPUT")
    line = "decision=%s\nreason=%s\n" % (decision, reason.replace("\n", " "))
    if path:
        with open(path, "a", encoding="utf-8") as fh:
            fh.write(line)
    print("%s: %s" % (decision, reason))


def main():
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as fh:
        pr = json.load(fh)["pull_request"]
    settings = read_settings(SETTINGS)
    labels = {l["name"].lower() for l in pr.get("labels", [])}
    excluded_labels = {s.lower() for s in settings.get("excluded_labels", [])}
    prefixes = settings.get("excluded_title_prefixes", [])
    test_bases = settings.get("test_base_branches", [])

    head_repo = (pr.get("head", {}).get("repo") or {}).get("full_name")
    base_repo = (pr.get("base", {}).get("repo") or {}).get("full_name")
    if head_repo != base_repo:
        return out("skip", "fork: a pull request from a fork can't read the repository secrets, so it was not reviewed")
    if pr.get("draft") and pr.get("base", {}).get("ref") not in test_bases:
        return out("skip", "draft: drafts are not reviewed")
    hit = sorted(labels & excluded_labels)
    if hit:
        return out("skip", "excluded label: %s" % ", ".join(hit))
    title = pr.get("title") or ""
    for prefix in prefixes:
        if title.startswith(prefix):
            return out("skip", "excluded title prefix: %s" % prefix)
    return out("review", "qualifies")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # fail closed: no review, run marked failed
        print("gate failed: %s" % exc, file=sys.stderr)
        sys.exit(1)
