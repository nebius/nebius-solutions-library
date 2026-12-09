#!/usr/bin/env bash
# Step 6: post the review comment on the PR. One comment per version of the code: when the
# code is the same as in the latest review comment (a re-run, an empty commit), that comment is
# updated in place; when new commits have changed the code since then, a new comment is posted
# and the earlier ones stay. "Same code" is the same tree of the PR's head commit. Every posted
# comment ends with a visible "Reviewed commit <short sha>" line and a hidden run marker.
# The only write in the whole workflow. Never run under a practice run.
# Needs: GH_TOKEN, REPO, PR, HEAD_SHA. Argument: the comment file.
set -euo pipefail

if [ -n "${PRACTICE:-}" ]; then
  echo "practice run: not posting" >&2
  exit 1
fi
file="${1:-.review/out/comment.md}"
[ -s "$file" ] || { echo "no comment file: nothing to post" >&2; exit 1; }

marker='<!-- pr-review-automation -->'
tree="$(gh api "repos/$REPO/git/commits/$HEAD_SHA" --jq .tree.sha)"
[ -n "$tree" ] || { echo "could not read the head commit's tree" >&2; exit 1; }

body="$(mktemp)"
{ cat "$file"; printf '\n\nReviewed commit %s\n<!-- pr-review-automation-run commit=%s tree=%s -->\n' "${HEAD_SHA:0:7}" "$HEAD_SHA" "$tree"; } > "$body"

# The latest review comment this workflow posted: its id, and the tree it reviewed.
latest="$(gh api --paginate "repos/$REPO/issues/$PR/comments" \
  --jq ".[] | select(.user.login == \"github-actions[bot]\") | select(.body | startswith(\"$marker\")) | [.id, ((.body | capture(\"tree=(?<t>[0-9a-f]{40})\") | .t) // \"\")] | @tsv" \
  | tail -n1)"
last_id="${latest%%$'\t'*}"
last_tree=""
[ -n "$latest" ] && last_tree="${latest#*$'\t'}"

if [ -n "$latest" ] && [ "$last_tree" = "$tree" ]; then
  gh api -X PATCH "repos/$REPO/issues/comments/$last_id" -F "body=@$body" --silent
  echo "same code as the latest review: updated comment $last_id"
else
  gh api -X POST "repos/$REPO/issues/$PR/comments" -F "body=@$body" --silent
  echo "code changed since the latest review (or no review yet): posted a new comment"
fi
