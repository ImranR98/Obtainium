# Optional release PR (`dev` → `main`)

Shared final step for `issue-triage` and `review-and-merge-prs`. Run it only after the final
report and only if the user approves the release step. The normal no-push rule still applies
otherwise.

## When to offer

Fetch and inspect the state first:

```bash
git fetch origin main dev --quiet
git log --oneline origin/main..dev
gh pr list --repo "$REPO" --base main --head dev --state open --json number,url,title
```

- If `dev` has no commits ahead of `origin/main` and there is no open `dev` → `main` PR,
  report that and skip this step.
- If a `dev` → `main` PR is already open, reuse it — do not create a duplicate. An internal
  `dev` → `main` PR skipped during the PR review pass is handled here once the user approves.
- Otherwise ask whether the user wants a release PR from `dev` to `main`. Do not push, open,
  or merge anything without explicit approval.

## Create the PR (only when approved and none exists)

1. **Version bump only if the current version is already released.** Read the version from
   `pubspec.yaml` and its base tag (`1.7.5+2363` → `v1.7.5`). Check whether that version has
   already shipped with `git fetch --tags --quiet` + `git tag --list "v<base>"` and
   `gh release view "v<base>"`. If either exists, increment the patch and build number by one
   (for example `1.7.4+2362` → `1.7.5+2363`) and commit it as `Increment version`. If the
   version is not yet released — for example `dev` already carries an unreleased bump — leave
   it alone. This approved step is the exception to the no-version-bump rule in `AGENTS.md`.
2. **Push and create the PR.** Push `dev`, then create the PR against `main`:

   ```bash
   gh pr create --repo "$REPO" --base main --head dev \
       --title "<short title>" --body-file <file>
   ```

   - Title: short, in the maintainer's style (e.g. `Various fixes and improvements`).
   - Body: a bullet list of shortened, user-facing commit summaries, each ending with its
     issue/PR reference. Build it from `git log --oneline origin/main..dev`.
   - Omit non-user-facing commits: version bumps, dependency/toolchain updates, test-only
     changes, dev tooling/skill changes, and merge commits.

## Checks and merge (both paths)

1. Wait for required checks with `gh pr checks <n> --watch`. Report the PR URL and status.
2. Ask separately whether to merge. Never merge without a separate explicit approval.
3. If approved, merge with a merge commit and keep `dev`:

   ```bash
   gh pr merge <n> --repo "$REPO" --merge --delete-branch=false
   ```

4. Record the PR URL and merge commit (or open state) in the ledger and final report.
