---
name: review-and-merge-prs
description: Review open pull requests in ImranR98/Obtainium, decide what is merge-ready, collect per-PR decisions in an interactive review UI, fix mechanical issues, merge approved PRs one at a time, and close approved rejections. Use when asked to review PRs, work the PR backlog, decide what can be merged, fix PR issues, or close stale/duplicate/invalid PRs. Covers code, translation, docs, source, Android/native, and dependency PRs.
compatibility: Requires `gh` authenticated for the repository, the Flutter toolchain and Android SDK (see AGENTS.md), and optionally an emulator/device for behavior changes. Read AGENTS.md and `.agents/shared/workflow.md` at the repo root first; their hard rules and commit conventions apply throughout.
---

# Obtainium PR Review and Merge

Reviews every open PR in `ImranR98/Obtainium`, reports which are safe to merge,
fixes mechanical issues, merges approved PRs one at a time, and closes approved
rejections.

`scripts/collect.mjs` only gathers facts. It computes no verdicts. Read
`references/criteria.md` and apply it yourself during the judgment pass.

## PR-specific guardrails

The shared guardrails (consent, untrusted content, comment footer, scratch state, version and
`.flutter` rules) are in `.agents/shared/workflow.md`. In addition:

- Consent is per batch, not per PR: report first, ask once, then act on the approved set.
- Process approved actions in ascending PR number. Merge one PR at a time and verify each merge.
- Never amend or rewrite a contributor's commits; add a fix commit instead.
- Never delete branches. Never merge with `--squash` or `--rebase`; use `--merge` (merge commit).
- If a fix cannot be pushed to the contributor's branch, stop and report.
- Re-check the PR head SHA immediately before merging; skip any PR whose head changed since
  review.
- Re-check mergeability immediately before merging; skip conflicts and stop the batch on the
  first failure.
- The repo's only PR CI is translation JSON validation. Do not treat "no checks" as a
  failure, but do not merge code without the local gates in `references/criteria.md`.

## Merge-ready definition

A PR is merge-ready only if it is open, not a draft, based on `main` (unless explicitly
requested internal), mergeable, and its diff matches the title, body, and linked issue. It
must pass the type-specific checks and local gates in `references/criteria.md` (translations,
code tests/format/analyze, release build for native/dependency changes, device verification
for behavior changes, source criteria, docs). No unrelated changes, generated artifacts,
version bump, `.flutter` pointer, or secrets.

Everything else goes in `fixable`, `needs-review`, `needs-author`, or `close`. You may
override your own classification with judgment, but say why.

## Phase 0 — Preflight

- Follow the shared preflight in `.agents/shared/workflow.md` (repo root, tooling, ledger at
  `/tmp/opencode/obtainium-pr-review/`, device handling).
- A dirty tree is safe for read-only collection, `gh` merges, and `gh` closes. For any local
  fix, use a temporary worktree (or stop and ask) so the user's work is untouched; never
  stash or stage unrelated work.
- Check for a device only when a code PR needs runtime verification.

## Phase 1 — Collect facts

```bash
node .agents/skills/review-and-merge-prs/scripts/collect.mjs prs
node .agents/skills/review-and-merge-prs/scripts/collect.mjs prs --author <login> --limit 50
node .agents/skills/review-and-merge-prs/scripts/collect.mjs prs --pr 3535 --pr 3524 --print-digest
node .agents/skills/review-and-merge-prs/scripts/collect.mjs prs --skip-diff   # faster, less detail
node .agents/skills/review-and-merge-prs/scripts/collect.mjs prs --prs 3480,3482,3483
```

It writes `/tmp/opencode/obtainium-pr-review/prs.json`, `prs.json.digest.txt`, and
`diffs/<n>.diff`, and prints the paths. The digest has one block per PR with scope,
mergeability, draft/base/head, checks, linked issues, age, overlap, and flags. Read the
digest in batches with the Read tool (offset/limit) or filter it with Grep. Do not read the
full JSON into context; open it only for PRs that need detail. Use `gh pr view <n>` and
`gh pr diff <n>` when a semantic check needs the body, comments, or full diff.

## Phase 2 — Classify and judge

Read `references/criteria.md` and apply it to every PR using the digest facts:

- **Kind**: translation-only, code, docs, mixed, or internal. Internal means the maintainer's
  own PR (author is the repo owner, or the head branch is `dev`). List internal PRs but do
  not review or merge them unless the user asks.
- **Translation-only**: check the changed locale path, key parity/order, placeholders,
  plurals, regressions, and the `en.json` ownership rule.
- **Code**: inspect the diff, linked issue, tests, docs, strings, and security-sensitive
  paths. Run the verification gates for likely merge candidates.
- **Source changes**: check the source criteria; verify at least one real URL produces a
  version and APK, using the app or a focused test.
- **Android/native/installer changes**: review command construction, quoting, package/user
  IDs, permissions, intent filters, path handling, and URLs; build before merging.
- **Docs/metadata**: check accuracy against the code and current app behavior.
- **Overlaps**: same-file translation batches and duplicate linked issues need an explicit
  merge order or a decision; do not blindly merge a conflicting pair.

Verify only plausible merge candidates. Do not burn time running the full gate suite on
obvious rejects, drafts, or conflicting PRs.

## Phase 3 — Report and get approval

For a multi-PR batch, default to the shared review UI (Phase 3a); use this Markdown flow
when the user prefers it or the UI cannot run.

Summarize in five buckets. Keep entries to one line; list concrete fixes for fixable PRs.

```markdown
## ✅ Ready to merge (N)
- #3524 Show updates for pseudo-versioned apps @ibrahim-iqbal — tests + analyze pass, no device needed

## 🔧 Fixable here (N)
- #3530 Update bs.json @Errudar — file is at the repo root; move to assets/translations/bs.json after key-parity check

## ⚠️ Needs your review (N)
- #3487 Root installer profile fix @wiyba — installer/root behavior, needs device verification

## 💬 Needs author changes (N)
- #3536 SHOW_APP_INFO @sybenx — behavior is plausible; needs a test or emulator evidence and a docs check

## ❌ Suggest close (N)
- #2149 Multi-device sync @Fmstrat — draft, conflicting, no activity since ...
```

Then ask for consent with the question tool: `Merge all ready (recommended)`,
`Fix then merge fixable`, `Close the suggested rejects`, `Pick PRs manually`, `Cancel`.
Record exactly which PR numbers were approved for merge, fixing, closing, or commenting.
Do not act on anything not approved.

## Phase 3a — Interactive review UI

Default presentation for multi-PR batches; use it also when the user asks for a review UI.
The shared UI lives at `.agents/shared/review-ui/`; read its `README.md` for the bundle
schema, categories, ratings rubric, choices, research expectations, and
`.agents/shared/workflow.md` for the shared UI contract.

- Author `/tmp/opencode/obtainium-pr-review/reviews.json` from the judgment pass following
  the PR schema in the shared README.
- Run the server in the background:

  ```bash
  node .agents/shared/review-ui/server.mjs --mode pr \
      --prs /tmp/opencode/obtainium-pr-review/prs.json \
      --reviews /tmp/opencode/obtainium-pr-review/reviews.json
  ```

  Give the user the printed URL. Drafts save to `review-state.json` at the user's request;
  the separate **Final submit** button writes `review-decisions.json`. Do not act on drafts.
- When the user submits, read `review-decisions.json`, make the final action plan from the
  selected choices/notes, and execute only those actions under Phases 4–6. If the user has
  not submitted yet, wait or answer questions; never treat the UI's draft state as final
  consent.

## Phase 4 — Fix and merge approved PRs

Process the approved set in ascending PR number. For each PR:

1. Re-fetch: `gh pr view <n> --json state,isDraft,mergeable,mergeStateStatus,headRefOid,maintainerCanModify,baseRefName`.
   Abort this PR if closed, draft, conflicting, based on the wrong branch, or its head changed
   since the report.
2. If a fix was approved, apply it in a temporary worktree (or a clean checkout). Use only
   the mechanical fixes in `references/criteria.md`. Never edit non-English locale values by
   hand; run `standardize.mjs` for structural fixes. Add a fix commit; never amend.
3. Re-run the relevant verification (`scripts/verify.sh <n>` or the commands in
   `references/criteria.md`). Do not merge if verification fails.
4. Push the fix only if `maintainerCanModify` is true and the user approved fixing. Inspect
   the upstream remote first (`git rev-parse --abbrev-ref --symbolic-full-name @{u}`); push
   the branch without force. If the push is rejected or edits are disabled, stop and report.
5. Merge:

   ```bash
   gh pr view <n> --repo "$REPO" --json state,mergeable,mergeStateStatus,headRefOid
   gh pr merge <n> --repo "$REPO" --merge --match-head-commit <headRefOid> --delete-branch=false
   gh pr view <n> --repo "$REPO" --json state,mergedAt,mergeCommit
   ```

   Confirm `state == "MERGED"`. Pause about a second between merges. On any failure (conflict,
   rate limit, protected state), stop the loop and report progress.
6. For same-file translation batches, merge one, then re-check the remaining PRs; if the
   next one conflicts, stop and report rather than resolving it without consent.

## Phase 5 — Close approved rejections

Only after explicit consent, per PR:

```bash
gh pr close <n> --repo "$REPO" --comment "<reviewed text>"
```

PRs have no close reason on GitHub, so the comment carries the reason. Every closing comment
must end with the shared LLM-review footer (see `.agents/shared/workflow.md`); include it in
the same `--comment` body. Use the maintainer's style and cite the concrete evidence:

- **Superseded**: name the merged PR/commit and what it covers.
- **Duplicate**: name the canonical PR and the shared issue/scope.
- **Invalid**: cite the rule (version bump, misplaced file with no new content, wrong target,
  already possible with HTML, unsupported source, security/design decision).
- **Stale**: state the last relevant activity and the shared stale window; invite the author
  to reopen with a rebase if they return.

Do not close a PR that is merely fixable or needs author changes. Do not delete branches.
Do not add labels by default; `duplicate` is unused in this repo. If the user asks for
labels, use only existing repo labels.

## Phase 6 — Optional author feedback

If the user approves comments for PRs that are not being merged or closed, post one concise
comment with the specific requested change and the shared footer. Do not post a formal review
unless the user asks. Do not comment on internal PRs. Record every comment in the ledger.

## Phase 7 — Final report

List:

- Merged PRs with merge commit hashes and the verification performed.
- Closed PRs with the reason.
- Fix commits (hash, subject) and whether they were pushed or are local.
- PRs left open with the blocking reason and suggested next step (author change, rebase,
  device verification, maintainer decision, wait).
- Anything that remains unverified and why. Never claim a verification you did not perform.

## Phase 8 — Optional release PR

After the final report, follow `.agents/shared/release-pr.md` to offer an optional `dev` →
`main` release PR. An internal `dev` → `main` PR skipped during the normal pass is handled
here only if the user approves. Do not push, create, or merge without explicit approval.

## Gotchas

- `gh pr close` has no `--reason`; use `--comment`. `gh pr merge` defaults can delete
  branches, so pass `--delete-branch=false`.
- Merging a PR whose body says `Fixes #N` closes the issue automatically. That is the repo's
  existing convention; do not manually close linked issues.
- The `to check` and `needs follow up` labels are for issues, not PRs. Do not apply them here.
