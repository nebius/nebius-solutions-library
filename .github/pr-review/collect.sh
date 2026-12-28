#!/usr/bin/env bash
set -euo pipefail
# Fetch objects only. Never switch to, initialize submodules from, or execute PR content.
auth="$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
git -c "http.extraheader=AUTHORIZATION: basic $auth" fetch --no-tags --quiet \
  "https://github.com/$REPO.git" "+refs/pull/$PR/head:refs/review/pr" 2>/dev/null
python3 .github/pr-review/collect.py
