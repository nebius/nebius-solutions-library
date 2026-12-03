#!/usr/bin/env bash
# Step 6: post the comment on the PR, or update the one this workflow posted before.
# The only write in the whole workflow. Never run under a practice run.
# Needs: GH_TOKEN, REPO, PR. Argument: the comment file.
set -euo pipefail

if [ -n "${PRACTICE:-}" ]; then
  echo "practice run: not posting" >&2
  exit 1
fi
file="${1:-.review/out/comment.md}"
[ -s "$file" ] || { echo "no comment file: nothing to post" >&2; exit 1; }

marker='<!-- pr-review-automation -->'
existing="$(gh api --paginate "repos/$REPO/issues/$PR/comments" \
  --jq ".[] | select(.user.login == \"github-actions[bot]\") | select(.body | startswith(\"$marker\")) | .id" \
  | head -n1)"

if [ -n "$existing" ]; then
  gh api -X PATCH "repos/$REPO/issues/comments/$existing" -F "body=@$file" --silent
  echo "updated comment $existing"
else
  gh api -X POST "repos/$REPO/issues/$PR/comments" -F "body=@$file" --silent
  echo "posted a new comment"
fi
