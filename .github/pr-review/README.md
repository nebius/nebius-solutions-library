# Automated PR review

The bot gives advice in an issue comment. A maintainer decides whether to merge.
Disable **PR review automation** in Actions to stop publication.

## Execution and trust

- Production runs on open, synchronize, reopen and ready-for-review events. Only same-repository
  PRs targeting main enter the review job. Both jobs check out the trusted event commit
  (`github.sha`). Forks are excluded by policy. Drafts, Soperator labels and SCHED titles
  are skipped. The last two exclusions are configurable in [settings.yml](settings.yml).
- The read-only job verifies the fetched head against the event. It builds the merge-base diff
  and ordinary-file snapshots from Git objects. It never runs PR scripts or follows proposed
  symlinks. The 60,000-byte model budget includes only complete hunks. The manifest tracks
  omissions for every changed file. Missing inputs or no reviewable hunks stop publication.
- A checksum-pinned [Gitleaks release](https://github.com/gitleaks/gitleaks/releases/tag/v8.28.0)
  and local patterns scan the full change, including changed blobs beyond the cap, before
  Claude runs. A match or scanner failure stops the run for private investigation. This can
  include pre-existing sensitive content in a touched file. A match alone proves no violation.
- Only the model and verifier steps receive the pr-review environment secret
  `PR_REVIEW_API_KEY`. The verifier checks the result for the key and encoded fragments.
  Neither Claude pass gets a GitHub token, shell or write tool. Model output, stderr, raw
  patches and the built-in report stay off the console and out of artifacts.
- [verify.py](verify.py) checks module coverage, rule state, severity, old/new diff anchors,
  verification status and safe wording. The one-day handoff contains only scanned structured
  fields for the comment and coverage. The publisher has no gateway key. It validates these
  fields again, renders the comment with the same code, scans it and checks the live head,
  source, target, open state, draft, labels and title immediately before writing. A late change
  produces a stale record. A push can still race the final API write, so the footer names
  the exact reviewed commit. Identical trees update the latest bot comment across pages.
  Changed trees get a new comment. There is no approval or merge operation.

## Review contract

- **AC1–AC6.** Verified blockers lead with “Blockers found” even on partial reviews.
  Fallback, omissions, uncovered areas and gaps produce “Review incomplete” in the absence
  of blockers. Otherwise the lead is “No blocking findings detected”. The renderer lists
  findings by level, shows coverage separately and suggests a next step. Counts and verdict
  come from the same evaluation used for publication.
- **AC7–AC9.** Use the Terraform fmt check for the reviewed SHA or report Not run.
  The existing CI exclusion for k8s-inference/terraform.tfvars.example is explicit.
  Check provider origin and compatible constraints per root and service-specific URL usage.
  Regional naming alone proves no failure. URL-4, URL-8 and URL-9 are paused.
- **AC10–AC13.** Scan the entire change. Withhold unsafe output and never quote secret
  fragments. Mark uncertain findings unverified and provide a check. A missing or unusable
  built-in report triggers a short fallback pass. A failed scanner always stops the run.
- See the [module author guide](../../.claude/skills/applying-review-modules/AUTHOR-GUIDE.md).
  Relative-link and anchor checks are candidates for manual confirmation, especially for
  generated Markdown. A changed action SHA can be confirmed from advertised upstream
  heads and tags. Other commits require manual verification. Remote workflow pinning is advice.

## Verification and rollout

Run `python3 -m unittest discover -s .github/pr-review -v` with Python 3.11 or later.
Set `TEST_GITLEAKS=1` with Gitleaks 8.28.0 on PATH to exercise the scanner locally.
Tests use temporary Git repositories and simulated GitHub and model responses. The separate
pull_request test workflow has read-only permissions and no environment secrets.

Before rollout, confirm scanner policy and exceptions with Security, restrict the pr-review
environment to main, retire test access, verify gateway limits and test the production
trigger. These are administrative checks outside this repository.

The 90-day run record carries the stage, reason, tool and head commits, and when available
the mode, scope, counts, verdict and comment ID. Use that ID to collect human-accepted
finding counts and first-pass review minutes separately. Compare measured time with the
estimated 20-minute baseline and five-minute target. Bot runtime cannot measure reviewer time.
