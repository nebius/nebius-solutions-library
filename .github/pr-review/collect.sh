#!/usr/bin/env bash
# Step 2: collect the diff, the PR details, the changed .tf files, the base-age facts and a
# read-only copy of the repository at the PR's merge-base into one input bundle.
# Read-only: it only reads from GitHub through the workflow's token. The checkout is the base
# branch tip (full history), so the working folder itself is the second read-only copy.
# Needs: GH_TOKEN, REPO, PR, HEAD_SHA, and the limits from settings.yml.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
bundle=".review/bundle"
mkdir -p "$bundle" .review/tf .review/out

cap="$(sed -n 's/^diff_size_cap:[[:space:]]*\([0-9]*\).*/\1/p' "$here/settings.yml" | head -n1)"
cap="${cap:-60000}"

gh api -H "Accept: application/vnd.github.v3.diff" "repos/$REPO/pulls/$PR" > "$bundle/diff.full"
total="$(wc -c < "$bundle/diff.full" | tr -d ' ')"
if [ "$total" -gt "$cap" ]; then
  head -c "$cap" "$bundle/diff.full" > "$bundle/diff.patch"
  truncated=true
  omitted=$((total - cap))
else
  cp "$bundle/diff.full" "$bundle/diff.patch"
  truncated=false
  omitted=0
fi
rm -f "$bundle/diff.full"

gh api "repos/$REPO/pulls/$PR" | jq \
  --argjson truncated "$truncated" --argjson omitted "$omitted" \
  '{title, body, labels: [.labels[].name], draft, head_sha: .head.sha, base_ref: .base.ref,
    author: .user.login, changed_files, diff_truncated: $truncated, omitted_chars: $omitted}' \
  > "$bundle/pr.json"

# The head version of each changed .tf file (up to 50), for the format check only.
gh api --paginate "repos/$REPO/pulls/$PR/files" \
  --jq '.[] | select(.status != "removed") | select(.filename | endswith(".tf")) | .filename' \
  | head -n 50 > .review/tf-files.txt || true
while IFS= read -r f; do
  [ -n "$f" ] || continue
  mkdir -p ".review/tf/$(dirname "$f")"
  gh api -H "Accept: application/vnd.github.raw" "repos/$REPO/contents/$f?ref=$HEAD_SHA" > ".review/tf/$f" || rm -f ".review/tf/$f"
done < .review/tf-files.txt
echo "collected: diff $total characters (cut: $truncated), $(wc -l < .review/tf-files.txt | tr -d ' ') .tf files"

# Base age, and the merge-base copy (Step 2, continued). A failure here never stops the review:
# the deeper checks that need it are reported as not run.
limit() { sed -n "s/^$1:[[:space:]]*\([0-9]*\).*/\1/p" "$here/settings.yml" | head -n1; }
far_commits="$(limit far_behind_commits)"; far_commits="${far_commits:-100}"
far_days="$(limit far_behind_days)"; far_days="${far_days:-60}"
auth="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
mb=""
if git -c "http.extraheader=$auth" fetch --no-tags --quiet "https://github.com/$REPO.git" "+refs/pull/$PR/head:refs/review/pr" 2>/dev/null; then
  mb="$(git merge-base HEAD refs/review/pr 2>/dev/null || true)"
fi
if [ -n "$mb" ] && git worktree add --detach --quiet .review/mergebase "$mb" 2>/dev/null; then
  behind="$(git rev-list --count "$mb..HEAD")"
  mb_date="$(git log -1 --format=%cs "$mb")"
  tip_date="$(git log -1 --format=%cs HEAD)"
  days=$(( ( $(date -d "$tip_date" +%s) - $(date -d "$mb_date" +%s) ) / 86400 ))
  far=false
  if [ "$behind" -gt "$far_commits" ] || [ "$days" -gt "$far_days" ]; then far=true; fi
  jq -n --arg mb "$mb" --arg mbd "$mb_date" --arg tipd "$tip_date" \
    --argjson behind "$behind" --argjson days "$days" --argjson far "$far" \
    '{merge_base: $mb, merge_base_date: $mbd, base_tip_date: $tipd, commits_behind: $behind, days_behind: $days, far_behind: $far}' \
    > "$bundle/base-age.json"
  echo "base age: $behind commits, $days days behind (far behind: $far)"
else
  echo '{"merge_base": null, "far_behind": false, "note": "the merge-base copy could not be prepared, so the deeper checks that need it were not run"}' > "$bundle/base-age.json"
  echo "base age: not available"
fi
