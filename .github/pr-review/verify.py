#!/usr/bin/env python3
"""Check the comment file before it is posted. Exit 0: fine to post. Exit 1: post nothing.

Checks: the hidden marker first; the lead paragraph starts with one of the three verdicts;
only the allowed sections, in order; the verdict agrees with the sections and with the last
line (the recommendation); a size limit; and nothing shaped like a full secret.
Uses no AI and no network.
"""
import re
import sys

MARKER = "<!-- pr-review-automation -->"
VERDICTS = {
    "Blockers found": "Request changes",
    "No blockers": "Leave comments",
    "Ready to approve": "Approve",
}
SECTION_ORDER = ["## Blockers", "## Suggestions", "## Nits", "## Validation"]
MAX_CHARS = 60000
SECRET_PATTERNS = [
    r"AKIA[0-9A-Z]{16}",
    r"gh[pousr]_[A-Za-z0-9]{30,}",
    r"github_pat_[A-Za-z0-9_]{30,}",
    r"(?<![A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}",
    r"nbt_[A-Za-z0-9]{12,}",
    r"ne1[A-Za-z0-9._-]{20,}",
    r"xox[abprs]-[A-Za-z0-9-]{10,}",
    r"-----BEGIN [A-Z ]*PRIVATE KEY-----",
    r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}",
    r"(?<![A-Za-z0-9+/=_.-])(?=[A-Za-z0-9+]*[A-Z])(?=[A-Za-z0-9+]*[a-z])(?=[A-Za-z0-9+]*[0-9])[A-Za-z0-9+]{40,}={0,2}(?![A-Za-z0-9+/=_.-])",
    r"(?<![0-9a-fA-F])[0-9a-fA-F]{64,}(?![0-9a-fA-F])",
]


def fail(msg):
    print("verify failed: %s" % msg, file=sys.stderr)
    sys.exit(1)


def main(path):
    try:
        text = open(path, encoding="utf-8").read()
    except OSError as exc:
        fail("no comment file (%s)" % exc)
    if not text.strip():
        fail("comment file is empty")
    if len(text) > MAX_CHARS:
        fail("comment is longer than %d characters" % MAX_CHARS)
    lines = text.split("\n")
    if lines[0].strip() != MARKER:
        fail("first line is not the hidden marker")
    if text.count(MARKER) != 1:
        fail("the marker must appear exactly once")

    # the lead paragraph: the first non-empty line after the marker
    lead = next((l for l in lines[1:] if l.strip()), "")
    lead_clean = lead.replace("*", "").replace("_", "").strip()
    verdict = next((v for v in VERDICTS if re.match(r"^%s\b" % re.escape(v), lead_clean)), None)
    if verdict is None:
        fail("the lead paragraph must start with one of %s" % list(VERDICTS))

    # the sections
    headings = [l.strip() for l in lines if re.match(r"^## ", l)]
    if headings != [h for h in SECTION_ORDER if h in headings]:
        fail("sections must be among %s, in that order; found %s" % (SECTION_ORDER, headings))
    if "## Validation" not in headings:
        fail("the Validation section is missing")
    has_blockers = "## Blockers" in headings
    has_suggestions = "## Suggestions" in headings
    if verdict == "Blockers found" and not has_blockers:
        fail("verdict says blockers but there is no Blockers section")
    if verdict != "Blockers found" and has_blockers:
        fail("a Blockers section needs the verdict 'Blockers found'")
    if verdict == "No blockers" and not has_suggestions:
        fail("verdict 'No blockers' needs at least one suggestion; otherwise it is 'Ready to approve'")
    if verdict == "Ready to approve" and has_suggestions:
        fail("verdict 'Ready to approve' cannot come with suggestions")

    # the last line: the recommendation, agreeing with the verdict
    last = next((l for l in reversed(lines) if l.strip()), "")
    m = re.match(r"^\**Recommendation:\**\s*(Approve|Request changes|Leave comments)\.?\**\s*$", last.strip())
    if not m:
        fail("the last line must be 'Recommendation: Approve.', 'Request changes.' or 'Leave comments.'")
    if m.group(1) != VERDICTS[verdict]:
        fail("recommendation '%s' does not match the verdict '%s' (expected '%s')" % (m.group(1), verdict, VERDICTS[verdict]))

    for pat in SECRET_PATTERNS:
        if re.search(pat, text):
            fail("something shaped like a full secret is in the comment")
    print("verify ok: %s / %s" % (verdict, VERDICTS[verdict]))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else ".review/out/comment.md")
