# Automated PR review

Reviews each qualifying pull request with Claude Code and posts one comment per version of the code
(a new comment when new commits change the code, the latest comment updated in place when the code is
the same). The comment is advice only: the workflow never approves, merges or changes code.

- **Runs:** `.github/workflows/pr-review.yml`, on `pull_request_target`, so the workflow always comes
  from the default branch and a PR cannot edit it. No PR code is checked out or run: the PR is read as data.
- **Skips:** drafts, forks, PRs labelled `Soperator`, titles starting with `SCHED` (see `settings.yml`).
- **Rules:** `.claude/skills/applying-review-modules/modules/` holds one Markdown file per check module.
  Add a module with a normal PR (see `AUTHOR-GUIDE.md` there); it is picked up on the next run.
- **API key:** the environment secret `PR_REVIEW_API_KEY` in the `pr-review` environment, which only
  allows runs from `main`. It reaches only the two AI steps; both runs refuse to read outside the
  checkout, and `leak_check.py` fails the run if the key appears in anything that is posted or logged.
- **Turn it off:** disable the workflow in the Actions tab, or delete `.github/workflows/pr-review.yml`.
- **Record of each run:** the `pr-review-record-<PR>` artifact (PR, commit, status, verdict).
