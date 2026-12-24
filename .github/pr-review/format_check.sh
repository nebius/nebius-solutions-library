#!/usr/bin/env bash
# Step 2 (continued): run `terraform fmt -check` on each changed .tf file and write the report.
# The report is a bundle file the review reads. It never changes any file.
set -uo pipefail

report=".review/bundle/format-check.md"
mkdir -p .review/bundle

if ! command -v terraform >/dev/null 2>&1; then
  echo "Format check not run: terraform is not installed in this run." > "$report"
  exit 0
fi
if [ ! -s .review/tf-files.txt ]; then
  echo "Format check: no changed .tf files." > "$report"
  exit 0
fi

failed=()
count=0
while IFS= read -r f; do
  [ -n "$f" ] && [ -f ".review/tf/$f" ] || continue
  count=$((count + 1))
  if ! terraform fmt -check "$(pwd)/.review/tf/$f" >/dev/null 2>&1; then
    failed+=("$f")
  fi
done < .review/tf-files.txt

if [ "${#failed[@]}" -eq 0 ]; then
  echo "terraform fmt -check passed for all $count changed .tf files." > "$report"
else
  printf 'terraform fmt -check failed for: %s\n' "$(IFS=', '; echo "${failed[*]}")" > "$report"
fi
cat "$report"
