#!/usr/bin/env bash
# Step 3 (first part): run Claude's built-in code review on the PR's own changes, as its own
# headless run, and save what it reports into the input bundle as builtin-review.md.
#
# It runs BEFORE the module review, with no GitHub token in its environment and no way to write:
#   - it may read the checkout (the base branch tip, never the PR's files) and run only
#     read-only git commands over the local copy of the PR (diff, log, show, merge-base,
#     rev-parse, ls-tree), never an option that writes a file;
#   - it is never given the flags that post comments, apply fixes or start the cloud review;
#   - this script, not the AI, saves its output.
# A failure here never stops the review: with no file (or an empty one) the module review
# carries on with its own short general-correctness pass and says so in the comment.
# Needs: ANTHROPIC_API_KEY and ANTHROPIC_BASE_URL (set by the workflow). Never GH_TOKEN.
set -uo pipefail

bundle=".review/bundle"
out="$bundle/builtin-review.md"
raw=".review/builtin-review.raw"
max_chars=40000          # the longest result kept; the rest is cut
turns=30                 # turn cap for this run
limit_seconds=480        # 8-minute limit for this run
mkdir -p "$bundle" .review
rm -f "$out" "$raw"

if [ -n "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]; then
  echo "built-in review not run: a GitHub token is present in this step's environment"
  exit 0
fi

mb="$(jq -r '.merge_base // empty' "$bundle/base-age.json" 2>/dev/null || true)"
if [ -z "$mb" ] || ! git rev-parse --verify --quiet "refs/review/pr^{commit}" >/dev/null; then
  echo "built-in review not run: the merge-base or the PR's head commit is not available locally"
  exit 0
fi

# The target is the range from the PR's merge-base to its head: exactly what the PR adds.
target="$mb..refs/review/pr"
timeout "$limit_seconds" claude -p "/code-review $target" \
  --max-turns "$turns" \
  --allowedTools "Read" "Grep" "Glob" \
    "Bash(git diff:*)" "Bash(git log:*)" "Bash(git show:*)" "Bash(git merge-base:*)" \
    "Bash(git rev-parse:*)" "Bash(git ls-tree:*)" \
  --disallowedTools "Write" "Edit" "NotebookEdit" "WebFetch" "WebSearch" \
    "Bash(git * --output*)" "Bash(git * --no-index*)" "Bash(gh:*)" "Bash(curl:*)" "Bash(wget:*)" \
  --settings '{"permissions":{"blockReadsOutsideWorkingDirectories":true}}' \
  > "$raw" 2> .review/builtin-review.err
status=$?

if [ "$status" -ne 0 ] || [ ! -s "$raw" ] || ! grep -q '[^[:space:]]' "$raw"; then
  echo "built-in review gave nothing usable (exit $status); the module review will use its own pass"
  rm -f "$raw"
  exit 0
fi
head -c "$max_chars" "$raw" > "$out"
rm -f "$raw"
# A result that holds the API key (or a piece of it) is dropped, never passed on.
if ! LEAK_CHECK_VALUE="${ANTHROPIC_API_KEY:-}" python3 .github/pr-review/leak_check.py "$out"; then
  rm -f "$out"
  echo "built-in review dropped: its result may contain part of the API key"
  exit 0
fi
echo "built-in review saved: $(wc -c < "$out" | tr -d ' ') characters"
exit 0
