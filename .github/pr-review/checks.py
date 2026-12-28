"""Collect evidence for NEW-3 and NEW-6 without executing any proposed files."""
import difflib
import functools
import os
import re
import subprocess
from urllib.parse import unquote, urlsplit

USES = re.compile(r"""^\s*(?:-\s*)?uses:\s*['"]?([A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*)(?:/[\w./-]+)?@([^\s'"#]+)""")
LINK = re.compile(r"\]\(([^\s()]+)(?:\s+[^)]*)?\)")


@functools.lru_cache(maxsize=32)
def upstream(repo):
    """A tip or peeled tag advertised by the named project confirms origin."""
    try:
        refs = subprocess.check_output(
            ["git", "ls-remote", "--heads", "--tags", f"https://github.com/{repo}.git"],
            env={"PATH": os.environ["PATH"], "GIT_TERMINAL_PROMPT": "0"},
            stderr=subprocess.DEVNULL, timeout=8)
        return {line.split()[0].decode() for line in refs.splitlines()}
    except (OSError, subprocess.SubprocessError):
        return set()


def actions(path, old, new):
    lines = new.splitlines()
    diff = difflib.SequenceMatcher(None, old.splitlines(), lines, autojunk=False)
    changed = (n for op, _, _, start, end in diff.get_opcodes() if op != "equal"
               for n in range(start, end))
    for index in changed:
        number = index + 1
        match = USES.match(lines[index])
        if not match:
            continue
        repo, ref = match.groups()
        if not re.fullmatch("[a-fA-F0-9]{40}", ref):
            result = "unpinned"
        elif ref.lower() in upstream(repo):
            result = "confirmed"
        else:
            result = "unverified"
        yield dict(rule="NEW-6", file=path, line=number, result=result)


def resolves(root, source, link):
    url = urlsplit(link)
    if url.scheme or url.netloc:
        return True
    path = unquote(url.path)
    target = root / source
    if path:
        target = ((root if path.startswith("/") else target.parent) / path.lstrip("/")).resolve()
    if not target.is_relative_to(root) or not target.exists():
        return False
    if not url.fragment or target.suffix.lower() != ".md":
        return True
    text = target.read_text(errors="replace")
    headings = re.findall(r"^#{1,6}\s+(.+)$", text, re.M)
    anchors = {re.sub(r"[^\w -]", "", title.lower()).strip().replace(" ", "-") for title in headings}
    anchors.update(re.findall(r"""(?:id|name)=["']([^"']+)["']""", text))
    return unquote(url.fragment) in anchors


def evidence(old, new, files):
    """Return candidates for contextual review, never a verdict."""
    old, new = old.resolve(), new.resolve()
    for item in files:
        path = item["file"]
        if path.startswith(".github/") and path.endswith((".yaml", ".yml")) and (new / path).is_file():
            before = (old / path).read_text(errors="replace") if (old / path).is_file() else ""
            yield from actions(path, before, (new / path).read_text(errors="replace"))
    for doc in new.rglob("*.md"):
        if not doc.is_file():
            continue
        path = str(doc.relative_to(new))
        previous = (old / path).read_text(errors="replace") if (old / path).is_file() else ""
        prior = set(LINK.findall(previous))
        for number, line in enumerate(doc.read_text(errors="replace").splitlines(), 1):
            for link in LINK.findall(line):
                if not resolves(new, path, link) and (link not in prior or resolves(old, path, link)):
                    yield dict(rule="NEW-3", file=path, line=number, result="verify_relative_link")
