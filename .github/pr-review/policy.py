"""Load policy from the trusted Markdown, independently of the model's opinion."""
import re
from pathlib import Path

MODULES = Path(__file__).resolve().parents[2] / ".claude/skills/applying-review-modules/modules"
REQUIRED = {"api-urls", "terraform", "security-secrets", "library-standards",
            "reusability", "shared-modules", "ci-workflows", "k8s-manifests"}
LEVELS = ("blocker", "suggestion", "nit")


def load(directory=MODULES):
    rules, modules = {}, set()
    for path in sorted(directory.glob("*.md")):
        header, *entries = path.read_text().split("\n### ")
        fields = dict(line.split(": ", 1) for line in header.splitlines() if ": " in line)
        name = fields["module"]
        if (not entries or not re.fullmatch("[a-z0-9-]+", name) or name in modules
                or not fields["applies_to"] or not fields["owner"] or not fields["guideline"]):
            raise ValueError("invalid module")
        modules.add(name)
        for entry in entries:
            title, body = entry.split("\n", 1)
            rule, state, level = title.split(" | ")
            if (rule in rules or not re.fullmatch(r"[A-Z0-9]+-\d+", rule)
                    or state not in {"active", "advisory", "paused"}
                    or level not in (*LEVELS, "validation") or not body.strip()
                    or not all(re.search(r"^" + label + r": .+", body, re.M)
                               for label in ("Pass", "Check"))):
                raise ValueError("invalid rule")
            rules[rule] = (name, state, level)
    if not REQUIRED <= modules:
        raise ValueError("missing module")
    return rules
