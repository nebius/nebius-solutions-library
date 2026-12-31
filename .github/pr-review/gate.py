#!/usr/bin/env python3
"""Step 1: decide whether to review this pull request or skip it.

Reads the event and the settings file (both from trusted places: the event from
GitHub, the settings from the trusted checkout). Writes decision=review|skip and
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


def exclusion(pr, repo, sha):
    """Use the same checks on the event and the live PR immediately before posting."""
    settings = read_settings(SETTINGS)
    if not repo or (pr["head"]["repo"] or {}).get("full_name") != repo:
        return "fork"
    if pr["base"]["repo"]["full_name"] != repo or pr["base"]["ref"] != "main":
        return "target"
    if pr["head"]["sha"] != sha:
        return "head_changed"
    if pr["state"] != "open":
        return "closed"
    if pr["draft"] is not False:
        return "draft"
    labels = {label["name"].casefold() for label in pr["labels"]}
    if any(s.casefold() in labels for s in settings["excluded_labels"]):
        return "excluded_label"
    if pr["title"].startswith(tuple(settings["excluded_title_prefixes"])):
        return "excluded_title"
    return None


if __name__ == "__main__":
    try:
        with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as fh:
            reason = exclusion(json.load(fh)["pull_request"], os.environ["REPO"], os.environ["HEAD_SHA"])
        if reason:
            out("skip", reason)
        else:
            out("review", "qualifies")
    except Exception:
        sys.exit("gate failed")
