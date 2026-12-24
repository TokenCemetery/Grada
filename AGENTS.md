# AGENTS.md

## Repository Behavior

- Update project-scoped documents in the same change if behavior they describe is affected.

## Track Work in GitHub Issues

Open GitHub issues only for user-requested features and bugs that existed before the current task began.

- Fix uncommitted defects without an issue, even if they predate the current task.
- Fix defects introduced by the current implementation as part of the same task. Do not open a separate issue, even if the change was already committed or the defect surfaced during review.
- For eligible work, search open and closed issues first. If no match exists, open an issue before implementing the feature or fixing the bug.

```console
gh issue list --state all --search "keyword sort:created-asc"   # look for an existing issue first, oldest first
gh issue create --title "..." --body-file body.md --label "bug,P2"
```

- Title states what is wrong or what should exist. Body gives the steps to reproduce, or what "done" looks like, plus the files involved.
- Use `--body-file` (inline double quotes execute backticks, deleting paths/identifiers).
- Label from `.github/workflows/labels.yml` (source of truth; only use declared labels).
- One type (`bug`, `feature`, `refactor`, `chore`, `docs`, `security`) + one priority (`P0`–`P3`). Add `needs-triage`, `needs-repro`, `blocked`, `declined`, `stale`, `help-wanted` as needed.
- All issues (open/closed) carry both labels, so queries by type/priority return full history.
- Comment findings and attempts to spare repeat investigation.
- Reference the issue from the commit or pull request that fixes it (`Fixes #12`), so it closes together with the change.

## Artifact Quality

- Every artifact must be complete, actionable, internally consistent, and specific enough to verify.
- No placeholders, TODOs, unsupported claims, or missing required sections unless the user requests a draft.
- Every section and example must contribute to the outcome. Remove anything that does not.
- Examples must be narrow, direct, complete, and consistent with actual repo interfaces.
- Self-review every non-trivial artifact for placeholders, contradictions, scope drift, and missing verification. Fix issues before presenting.
