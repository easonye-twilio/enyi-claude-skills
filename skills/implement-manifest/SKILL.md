---
name: implement-manifest
description: >-
  Execute an implementation manifest: dispatch each PR bucket to its own worktree
  in dependency order, stack dependent branches, open a draft PR per bucket, and
  run an independent find-only review of each. Use when the user invokes /implement-manifest,
  or asks to execute/run a manifest produced by /tickets-to-manifest. Uses Orca
  orchestration when available and falls back to in-process worktree subagents.
---

# Implement manifest

Executes a manifest bucket by bucket. One bucket → one worktree → one worker →
one draft PR.

## Outcome

Every bucket in the manifest ends the run in one of these states, and the manifest file
is updated to match. No bucket is silently skipped.

- `done` with a draft PR URL.
- `failed` with the reason.
- **Blocked**: never dispatched, because it is `Autonomous: no` or because a bucket it
  depends on (directly or through the stack) is not `done`. Its manifest `Status` stays
  `pending`; the final report shows `blocked: <reason>` (`needs foreground run`, or
  `blocked by <bucket>`). A blocked bucket is a result, not an omission.
- **Unresolved**: left `dispatched` because liveness or the PR could not be checked
  (Orca not ready, `gh` failed), reported with that reason. Never guess past it.
- **Ignored this run**: a `pending` bucket that was appended to the manifest after this
  coordinator parsed its buckets at step 1 (see Append below). It is outside the run's
  snapshot, left `pending`, and reported as `pending: appended mid-run` — a named state,
  not a silent skip. The user picks it up by re-invoking `/implement-manifest <slug>`.

Every `done` bucket also carries a review phase in its `Review` field
(`pending|reviewing|fixing|clean|capped`); a bucket is only fully settled when its
`Review` is `clean` (or `capped`, which forces `Status: failed`). See step 8.

**Append (mid-run intake).** `/tickets-to-manifest --append <slug>` may add `pending`
buckets to a live manifest at any time. This coordinator never rescans the file: it works
only from the bucket snapshot taken at step 1, so appended buckets are ignored this run
(above) and picked up by a later re-invoke. The manifest edit itself is lock-safe
(`manifest.py append`).

The turn ends with a per-bucket table and the review results.

`Status` takes exactly these values (the `ALLOWED` set in `scripts/manifest.py`):
`pending`, `dispatched`, `done`, `failed`, `unknown`. A worker's `STATUS: succeeded` is
not a bucket status: it becomes `done` only after step 8 verification passes, and
`STATUS: failed` becomes `failed` once the re-dispatch cap is spent (step 8). `unknown`
is only found in older manifests; this skill does not write it. Treat it like a `failed`
bucket: list it and ask before retrying.

Safe failure: preserve the worktree and report the bucket as `failed` or `unknown`.
Never delete a worktree to clear an error.

`<plugin-root>` below means the directory two levels above this skill's base directory
(it holds `scripts/`, `profiles/` and `references/`). Always substitute it as an absolute
path: a worker's cwd is its worktree, so a relative path would not resolve there.

## 1. Load the manifest

Take a path, or a slug resolved against `~/.claude/manifests/<repo-name>/`. If
several exist and none was named, list them and ask.

Parse buckets, dependencies, branch bases, per-bucket models, ticket keys,
`Autonomous`, `Guidance`, and `Architecture`. **This bucket list is the run's snapshot:**
the coordinator never re-reads the file to discover buckets later (it only re-reads single
fields with `manifest.py status`). A bucket appended after this point (`--append`) is not
in the snapshot and is left for a re-invoke (step 10).

Buckets already `done` are skipped, **except** a `done` bucket whose `Validated` is `fail`
(validation re-entry, below) **or** whose `Review` is still in flight —
`pending`, `reviewing`, or `fixing` (independent review was interrupted; resume it at step
8b/8c). A `done` bucket with `Review: clean` or `Review: capped` is settled and skipped.
If every bucket is `done` with `Review` `clean` (or treated as `clean`) and none is in
re-entry, say so and stop. (`failed` and blocked buckets are not "settled" for this purpose —
they still get listed and the user asked, via the re-entry and Outcome rules below.)

**Older manifests** may lack `Profile:`, `Run:`, `Worktree:`, `Dispatch:`, or numbered
checks. Infer the profile from the git remote's repo name (the exact-match rule in
`/validate-manifest` step 1; ask on none or several), treat a missing `Run:` as "no reattach
information", and treat free-text `Acceptance` as one unstructured check — say so in
the report rather than pretending it was itemized. Older fields often carry prose
after the value (`Status: done (2026-10-08, …)`, `Autonomous: no. <reason>`); the
first word is the value. Ignore sections the skill doesn't own (status logs, rollout
steps); never rewrite them.

**Missing `Review` field (manifests predating independent review).** Do not retroactively
review already-landed work: a `done` bucket with no `Review` field is treated as
`Review: clean` (settled, skipped). A not-`done` bucket with no `Review` field is treated
as `Review: pending` — it gets the full review once it reaches step 8.

**The review sidecar.** Independent-review findings and each worker's verified report live
in `~/.claude/manifests/<repo>/reviews/<slug>.md` (a `reviews/` SUBDIR, so the flat `*.md`
manifest glob never picks it up), written by the coordinator with the Write/Edit tool (the
Bash sandbox cannot write under `~/.claude/manifests`). It is not the manifest and not the
PR. Resume reads a bucket's **latest** `Attempt <n>` block from here, not from the PR
description. Each `Attempt <n>` block is keyed by a monotonic per-bucket sequence (one more
than the highest already in the sidecar) — **not** by any counter sum, because the counters
reset (a validation re-entry zeroes `Review-rounds`) and a sum could collide and make a stale
success look current.

**Each Attempt block carries a state**, so a dead re-dispatch can't be read as an old success:
- The coordinator **opens** the block as `state: dispatched` at claim time (first dispatch and
  every step-9 claim for an impl or fix worker), with `<n>` = highest + 1; that same `<n>` goes
  in the task spec's `Attempt:` line.
- On the worker's report, 8a **fills the same block**: `state: succeeded` with the
  `STATUS`/`PR`/`CHECKS` on a pass, or `state: rejected` on a failed/missing report.
- Resume treats a bucket as impl-verified only when the **latest** block is `state: succeeded`.
  A latest block still `dispatched` (worker died) or `rejected` means the attempt never landed
  → re-dispatch. Reviewer dispatches do **not** open Attempt blocks (they are not impl work).

**`gh` and every git command that talks to the remote (`fetch`, `push`, `ls-remote`)
fail inside the sandbox** (TLS certificate error), so run them with
`dangerouslyDisableSandbox`. A failed call tells you nothing about the remote: only a
`gh` call that succeeded and returned no rows means "no PR", and a failed `git fetch` is
a stop condition, not a warning (a stale `origin/<ref>` silently gives a wrong base).

**`Worktree:` holds an Orca worktree id (`<repoId>::<path>`) on the Orca backend and an
absolute path on the fallback backend.** Either way, find a bucket's worktree by its
branch with `git worktree list`, and never create a second worktree for a branch.

**Resume `dispatched` buckets before dispatching anything.** A `dispatched` bucket was
in flight when a previous coordinator stopped. The worktree and the Orca run may both be
gone; the branch and PR are what survive. A worker opens its PR *before* it finishes, so a
PR proves the work started, not that it finished — the sidecar's verified `Attempt <n>`
block proves that (above).

A `dispatched` bucket may hold any of three in-flight workers; its `Dispatch:` points at
whichever is current, and its `Review` field says which phase it is in:
- an **impl** worker (`Review` absent or `pending`, task title `<bucket title>`),
- a **reviewer** (`Review: reviewing`, task title `<bucket title> — review`),
- a **fix** worker (`Review: fixing`, task title `<bucket title>`).
Note a `done` bucket can also be `dispatched`-in-review: its `Status` is `done` but its
`Review` is `reviewing`/`fixing`, so step 1 does not skip it (above) — resume it the same
way, matching on the title its `Review` phase implies.

For each bucket, in this order:

1. **Is a worker still running?** Decide per bucket, not per manifest: a run can mix
   backends. (Commands are in `../../references/orca-backend.md`.)
   - The bucket has a `Dispatch:` id → it was an Orca worker. With Orca ready, reuse the
     manifest's `Run:`, never create a new one (it would orphan live workers), and
     `worker-list --run <runId>` for that id. A live worker → rejoin the wait loop and
     stop here for this bucket. If the Run no longer exists, say so and ask before
     creating a new one. With Orca not ready, liveness is unknown: leave the bucket
     `dispatched`, tell the user to start Orca, and do not look at the PR or re-dispatch.
   - `Dispatch: pending` → the Orca backend claimed the bucket and the coordinator
     stopped before recording the dispatch id, so a worker may be running unrecorded.
     Handle it like the case above (Orca not ready → leave it `dispatched`), but find the
     worker in the Run's `worker-list` by task title — the title the `Review` phase implies
     (`<bucket title> — review` when `Review: reviewing`, else `<bucket title>`), counting
     only live workers (earlier attempts reuse the title). One live match → write its
     `Dispatch:` and rejoin the wait loop. Several → stop and ask. None → not running.
   - `Dispatch: —`, or no `Dispatch:` field (older manifests) → it was an in-process
     agent, which does not survive a coordinator restart; treat the worker as not running.
     Whatever `Worktree:` holds, `Dispatch:` alone says which backend claimed the bucket.
2. **Not running → look for the PR:**
   `gh pr list --head <branch> --state all --json url,isDraft,state` (`--state all`: a
   merged or closed PR must show up too).
   - The call failed → unknown. Leave the bucket `dispatched` and say why.
   - Several PRs can come back for one branch. Use the open one if there is one,
     otherwise the most recent `MERGED`; treat `CLOSED` only when it is the sole result.
   - A `MERGED` PR → record `done` with the PR URL and note that it merged outside this run.
     A `CLOSED` one → record `failed` ("PR closed unmerged") and tell the user.
   - The bucket's **latest** (highest-numbered) `Attempt <n>` block in the sidecar
     (`reviews/<slug>.md`) is `state: succeeded`, with a `CHECKS:` record covering every
     acceptance ID (each `pass` or `pre-existing`) → the impl was already verified. Always read
     the latest block, never an earlier one — an older success must not mark a bucket that was
     since re-dispatched `done`. Set `Status: done`, `Review: pending` if not already, and
     continue at step 8b (independent review). If the latest block is `state: dispatched` (the
     re-dispatched worker died) or `state: rejected` or absent, the attempt never landed →
     re-dispatch (step 9); do not read an earlier success.
   - An open PR with no verified sidecar block, or no PR at all → the worker did not finish.
     Reuse the worktree holding `<branch>` and re-dispatch there (step 9); do not start over.
     If neither the branch nor a worktree exists (a crash between the claim and the first
     push), this is a fresh first dispatch: follow the backend's normal path.
     A resume-driven re-dispatch (the worker died with no report) does not increment
     `Redispatches`, `Fixes`, or `Review-rounds`.
   - A bucket (`done` or `dispatched`) whose `Review` is `reviewing` or `fixing`, with no live
     worker → the reviewer or fix worker died. Pick up at step 8b (re-run the review) or 8c
     respectively; a resume re-dispatch does not increment `Review-rounds`.

**Re-entry: `failed` and `done` + `Validated: fail` buckets.** A `failed` bucket is never
retried silently. A bucket with `Validated: fail` — `failed` (set by `/validate-manifest`)
or `done` (how older runs recorded it) — is a validation fix: re-dispatch it (step 9)
with the failure from `Evidence` as the change, unless `Fixes` has already reached 2;
then record `Status: failed` and `Validated: unverified` ("fix cap reached") so this
rule stops matching, and tell the user. `/validate-manifest` marks `fail` only on the
bucket that owns the failure, so a bucket blocked by another's failure is not here. Any
other `failed` bucket: list it and ask the user whether to retry.

Any re-entry re-dispatches code, so it also resets the review: a validation fix sets
`Review: pending` and `Review-rounds: 0` (a fresh review budget for the changed code, since
the old review no longer covers it). The bucket runs the full step-8 review again after the
fix verifies.

**Write state as it happens, not at the end.** Re-read the manifest and edit only the
field you are changing — never rewrite the whole file; `/validate-manifest` may be
editing it from another session.
Use `<plugin-root>/scripts/manifest.py set <manifest> <bucket> <field> <value>` for
each change (the Bash sandbox cannot write under `~/.claude/manifests`: if it reports
`Operation not permitted`, run it with `dangerouslyDisableSandbox`) and `<plugin-root>/scripts/manifest.py status <manifest>` to read state back; it rewrites one
field and leaves every other line alone.

**`Autonomous: no` buckets are never dispatched.** They carry an interactive gate
no worker and no coordinator can clear — typically a Design Systems review for a
new or extended console-ds pattern. List them for the user to run in the
foreground, and treat their dependents as blocked until the user says otherwise.
Say this up front, not after the fan-out.

The same goes for `pending` dependents of a `failed` or `unknown` bucket: never dispatch
them, and report them as blocked (see Outcome). They stay `pending`. A dependent already
`dispatched` is left to finish; one already `done` keeps its state, and the report notes
it sits on a failed parent.

## 2. Ticket status

Transition each bucket's ticket(s) via the `jira-inator:jira-ticket-updater`
skill, silently — no confirmation needed:

- **In Progress** right before that bucket is dispatched.
- **In Review** once its worker's report has passed impl verification (step 8a) and the PR
  URL is known — not when the worker merely reports done. (Independent review, step 8b,
  then runs against the PR; the ticket does not wait on it.)

## 3. Pick the execution backend

```bash
orca status --json | jq -r '.result.runtime.state // "absent"'
```

- `ready` → **Orca backend** (step 4).
- anything else → **fallback backend** (step 5). Say which one you picked and why,
  in one line. Do not try to start the Orca app unless the user asks.

The rest of the skill is backend-agnostic: same buckets, same task specs, same
acceptance. Only dispatch and result-collection differ.

## 4. Orca backend

Read `../../references/orca-backend.md` (relative to this skill's base directory)
and follow it. It covers run creation, guardrail checks, worktree and worker
dispatch, the wait loop, and stall recovery. Keep every `orca` command bare:
`orca … | jq …` and nothing else.

## 5. Fallback backend (no Orca)

Read `../../references/fallback-backend.md` (relative to this skill's base directory)
and follow it. It covers worktree creation with git from the PR base, `Agent` dispatch
into that worktree, and result collection.

## 6. The task spec

Substitute `<plugin-root>` (defined at the top) as an absolute path in the spec below.

Every worker gets the same five fields, verbatim from the manifest, plus the
protocol block. The coordinator adds nothing of its own to the manifest's fields (profile
rules were already applied when the manifest was planned; see Tier 1). This is the whole
contract; it is why worker output never needs to flood back into the parent.

```
Target:      <from manifest>
Change:      <from manifest>
Constraints: <from manifest>
Ownership:   This worktree only. Do not edit files outside the listed targets.
Attempt:     <the monotonic sidecar sequence the coordinator opened for this dispatch (one
             more than the highest Attempt already in this bucket's sidecar, or 1 on the
             first dispatch). A block label only — it never resets, so a counter reset
             cannot collide. The coordinator fills this same block with your report>
Acceptance:  <numbered checks from manifest>

Each acceptance check is a command and the result that counts as passing. Run every
one and record, per check ID, pass or fail with the evidence: exit code, test count,
the named test that passed. A check you could not run is a fail, not a skip.

When a check FAILS, before you report it failed, attribute it against the PR base — a
pre-existing failure is not yours to fix. Capture the head failure detail (the failing
test names or error), then get a clean tree and re-run ONLY that one failing check on the
base. Branch on whether your tree is dirty:
  git status --porcelain      # decide which path
  # If NON-EMPTY (uncommitted edits — e.g. a pre-commit acceptance pass):
  git add -A && git commit --no-verify -m wip-baseline   # throwaway; --no-verify skips hooks
  git checkout origin/<pr-base>          # detached
  <re-run only the one failing check>
  git checkout -                         # back to your branch
  git reset --mixed HEAD~1               # undo the throwaway commit, restore your edits
  # If EMPTY (your work is already committed — e.g. a post-commit re-run): skip the throwaway
  # commit and reset; just `git checkout origin/<pr-base>`, re-run, `git checkout -`.
(Do NOT use `git stash` — the stash stack is shared across the parallel workers' worktrees
and you could pop another worker's changes.) Verdict rule, strict: record `pre-existing`
ONLY when the base run executes AND produces the SAME named failures AND the check shows NO
additional failures on head. Any new failure, a mix, or a base run that cannot execute →
`fail` (default to blaming the change). NEVER baseline a test your change adds — it does not
exist on the base, and the mutation check already covers it. Only baseline checks whose
failure could predate the change.

<IF Mutation-check: yes>
For each new test that covers the change: break the code it covers, run the test
and confirm it FAILS, then restore the code, confirm the test passes again, and
confirm `git diff` shows no leftover mutation. A test that never fails proves
nothing. Report the mutation evidence under the check it supports.
</IF>

<IF the bucket has Guidance, i.e. it is set and not `none`:>
This repo owns how this work is built. Follow <Guidance> and do not improvise
an approach it covers.

The architectural decisions below were settled and approved by the user at
manifest time. Treat them as final. Where that skill asks you to confirm
architecture interactively, use these instead of prompting — you have no
user to prompt and any question tool you open will hang unanswered.

<Architecture block from manifest>

If you hit a decision this block does not cover, use your preamble's `ask`
command to reach the coordinator. Never open a local question UI.
</IF>

Do not start dev servers, Storybook, or anything else that binds a port —
other workers are running in parallel and will collide. Visual verification
is the coordinator's job, not yours.

<The profile's `## Suppressions` worker rule, verbatim. If the profile has no such
section, omit this rule and step 2 below, and tell the user the check is not configured.>

Branch is already checked out and based on <pr-base>. When acceptance passes:
  1. Commit following this repo's conventional-commit style; reference the
     ticket key(s) <keys> in the subject or footer.
  2. Verify you introduced no new suppressions. The check reads committed changes,
     so it runs after the commit:
       <plugin-root>/scripts/check-suppressions.sh <plugin-root>/profiles/<name>.md origin/<pr-base>
     Exit 1 means a hit on an added line: a blocking failure. Remove it and amend, or
     report `failed` with the rule you could not satisfy and why. A bucket that lands
     with a suppression is worth less than one that stops and asks. Exit 2 is a setup
     error: report it in STATUS rather than skipping the check.
  3. Push the branch.
  4. Open a DRAFT PR with `gh pr create --draft --base <pr-base>`, using the
     repo's .github/PULL_REQUEST_TEMPLATE.md. Title references <keys>. The
     description opens with a <=3-sentence paragraph covering what this does
     and why, before any bullets. Then report back.

You do NOT review your own work. A separate find-only reviewer, in a fresh session,
reviews the PR after you report (step 8); its findings route back to you as a re-dispatch
if anything is blocking. Do not run `/deepreview-branch` yourself.

`git fetch`, `git push` and `gh` fail inside the sandbox (TLS certificate error): run them
with the sandbox disabled.

You may use the in-process Agent tool for your own sub-tasks. You may NOT start
Orca workers — nesting depth is capped and it will fail.

Run every `orca` command (ask, send, worker_done) on its own, optionally piped to
`jq`, with no redirects and no `&&`/`;` chaining. Anything else runs it inside the
sandbox, where it reports "Orca is not running" even though Orca is up. If a send
still fails, say so in your last message and leave the pushed branch and open PR as they
are; the coordinator's resume (step 1) re-verifies from the branch and PR and re-dispatches
if it finds no verified report.

Report in exactly this shape, one line each, and nothing else:
  STATUS: succeeded | failed — <one-clause reason if failed>
  PR: <url>
  CHECKS: A1 pass (<evidence>); A2 pre-existing (base <sha>: <same failing names>); ...
  DISPUTED: F<n> — <evidence it is a false positive>; ... | none
Use `pre-existing` only under the strict baseline rule above; otherwise `pass` or `fail`.
Include the `DISPUTED:` line ONLY when you were re-dispatched to fix review findings and you
judge one a false positive; give concrete evidence, and fix every finding you do not dispute.
Do NOT paste diffs, logs, or file contents. Anything longer belongs in the PR description.
If a check fails and you cannot make it pass (and it is not pre-existing), report
STATUS: failed and say which check — that is what authorizes a coordinator re-dispatch.
If blocked on a decision only the coordinator can make, ask rather than guessing.
```

The report format is the token-efficiency mechanism. Worker tool output never
reaches the coordinator; only these lines do. Keep it that way.

## 7. Validation

Validation splits on whether a check needs a **shared resource**. Hermetic checks
run in the worker, in parallel. Anything needing a port, a browser, or an
authenticated session runs here, serially, exactly once.

### Tier 1 — in the worker, parallel

Headless: no ports, no auth, no browser, no deploy. This is the bucket's numbered
`Acceptance`, written at planning time from the profile's hermetic checks
(`../../profiles/<name>.md` relative to this skill's base directory). Repo-specific
rules in that section — e.g. disabling a shared build daemon — are applied at planning:
`/tickets-to-manifest` copies profile-wide rules into `Constraints` and bakes per-command
ones into `Acceptance`. Older manifests predate that. Before the first dispatch, read the
profile's hermetic section once; if a profile-wide rule is missing from a bucket's
`Constraints` and `Acceptance`, ask the user whether to add it to the manifest. Never
patch the spec silently, since workers get the manifest's text verbatim. The only profile
text copied into the spec at dispatch is the `## Suppressions` worker rule.

**E2E is not run locally.** CI runs it per PR. Running it again here is slow,
needs the app and auth, and tells you nothing the pipeline will not.

### Tier 2 — not this skill

Everything needing a shared resource — a browser, a dev server, a login, a deploy,
live API calls, real traffic — is the bucket's `Validation`, run by
**`/validate-manifest`** in a separate session. Those checks need one resource at a
time and get re-run after review fixes and rebases, which does not fit inside an
implementation run whose context is already spent on dispatch and review.

Do not start a dev server, log in, deploy, or drive a browser from this skill.

Every bucket with `Validation` checks stays `Validated: pending`; a bucket without
any is `Validated: n/a`, unless the manifest has no profile: then it stays `pending`
and `/validate-manifest` records it as `unverified`.

## 8. Verify, review, route

The worker no longer reviews its own code. This step has three parts: **8a** verifies the
impl report, **8b** runs an independent find-only reviewer, and **8c** routes the findings.
Nobody inspects their own work — the reviewer is a fresh session, a different model family
where one is available, and it finds but never fixes.

### 8a. Verify the impl

**Verify the report rather than redoing the work.** Read the `CHECKS:` line against
the bucket's acceptance list: every check ID must appear with `pass` **or** `pre-existing`
and concrete evidence. A `pre-existing` verdict carries `base <sha>: <names>` (step 6's
baseline rule) and is non-blocking — the coordinator trusts the worker's attribution and
does not re-run the check. A missing ID, a bare `fail`, or evidence that is only an
assertion ("tests pass") means the bucket is not done — re-dispatch (step 9). Do not re-run
the passing checks yourself; that is the work the evidence exists to save.

**Re-dispatch only when it can change the outcome.** Each bucket gets at most **2**
re-dispatches, counted in its own `Redispatches` field (never in `Notes`: other writes
replace that whole field and would reset the count; never reset it on success). Past the
cap, or when the same check fails the same way twice, record `failed` with the reason
and stop — do not loop. (A check that is `pre-existing` on both base and head is **not** a
"fails the same way twice" re-dispatch failure — it is the attributed pre-existing case and
does not burn the cap.)
Some report shapes can never pass, and re-dispatching them just burns the cap:
- An older manifest with unstructured `Acceptance` (step 1) has no check IDs: accept a
  single `CHECKS` entry with concrete evidence.
- A check the worker's sandbox cannot run (it needs a port, a login, or a deploy) is a
  planning mistake: record `failed`, and tell the user the check belongs in `Validation`.
- Judge a check by the result its text names, not by the exit code alone: "no matches
  expected" passes on a clean diff even though `grep` exits 1.

A few claims are cheap to check and costly to get wrong, so check them directly:

```bash
gh pr view <url> --json isDraft,baseRefName --jq '{isDraft, baseRefName}'
```

The PR must still be a draft and target the manifest's `PR base`. A worker that
marked its PR ready or targeted `main` instead of its parent broke the spec — fix the
PR state and record it in `Notes`.

Independently re-check each PR for suppressions the worker may have added and not
reported — do not take its word for it. From any checkout of the repo, using the
bucket's profile:

```bash
<plugin-root>/scripts/check-suppressions.sh <plugin-root>/profiles/<name>.md origin/<pr-base> <branch>
```

Exit 1 means the
bucket added a suppression: treat it as blocking regardless of what the worker
reported, and surface the underlying limitation to the user — a rule the code could
not satisfy without suppression is worth knowing about, not just a bad diff. Exit 2 is a
setup problem (profile missing or without `## Suppressions`, base ref not fetched), not
a finding: fix the setup or tell the user the check could not run; do not re-dispatch.

**When 8a passes**, the impl is verified: set `Status: done` and (if not already)
`Review: pending`, **fill this dispatch's open `Attempt <n>` block** in the sidecar
(`reviews/<slug>.md`) — set `state: succeeded` and record the worker's `STATUS`/`PR`/`CHECKS`
(the block was opened `dispatched` at claim time, step 9 / first dispatch; a bare failed or
missing report instead sets `state: rejected`). Transition the ticket to In Review (step 2),
and **unblock dependents** — they do not wait on the review (a later parent review-fix
propagates to them via step 9). Then continue at 8b.

### 8b. Independent review (find-only)

Set `Review: reviewing` and dispatch a reviewer against the PR. The reviewer **reuses the
bucket's `Dispatch:` slot** (the impl terminal was released at acceptance, so this is a
fresh worker — on Orca an `--agent codex` worker, task title `<bucket title> — review`). It
is find-only, and the three tiers, in order, are detailed in the backend references
(`../../references/orca-backend.md`, `../../references/fallback-backend.md`):

1. Orca `--agent codex` (cross-family), reading `../../references/review-brief.md`.
2. Local `codex` CLI, same brief, run with `dangerouslyDisableSandbox`.
3. A **fresh Claude session** running `/deepreview-branch … --worktree <path>` (same family,
   last resort) that returns only the `FINDINGS:` line — on Orca an `--agent claude` worker,
   on the fallback backend a find-only `Agent`. The coordinator never invokes
   `/deepreview-branch` itself: that would pull the full review transcript into the
   coordinator's context, which is exactly what a separate session avoids. Map its
   `critical`/`high` findings → `blocking`, `medium` → `nit`.

Pass the reviewer the bucket's profile `## Review standards` section (so promoted judgement
rules reach it) — see the brief and backends for exactly how. Record which family actually
reviewed.

The reviewer returns findings in the grammar `FINDINGS: F<n> <blocking|nit> <desc>` (or
`FINDINGS: none`). **The coordinator owns the stable IDs**, not the reviewer (each review is a
fresh session and cannot know prior numbers): record each returned finding in the sidecar
continuing the bucket's `F1, F2, …` sequence, status `open`. On a re-review after a fix, pass
the still-`open` prior findings into the reviewer spec so it can confirm them; any prior
`open` finding the re-review no longer reports is marked `fixed` in the sidecar. "Unresolved"
at the cap means a finding still `open` (neither `fixed` nor `disputed`).

**Carry disputed findings into the re-review explicitly** so a re-raise cannot burn the round
the dispute protects. Pass each `disputed` finding to the re-reviewer *by its existing ID,
with the worker's dispute evidence*, and ask it to **CONFIRM** (the dispute is wrong — the
defect is real) or **OVERTURN** (the dispute stands). A finding the reviewer re-raises that
matches a `disputed` one keeps that original ID and stays `disputed` unless the reviewer
CONFIRMs it with reasoning; it is **not** counted as a new blocking finding and does not open
a new round. Only a CONFIRM flips it back to `open` blocking.

**Enforce find-only mechanically, by comparison not by an absolute clean assertion.** Before
dispatching, snapshot the branch HEAD SHA, the PR `headRefOid`, and the full `git status
--porcelain` output. After the reviewer reports, take the same three again and require each to
**equal** its snapshot. Comparing for equality (rather than asserting a clean tree) means a
pre-existing untracked or dirty file that was already present does not false-flag an innocent
reviewer — only a change the reviewer introduced fails the check. A reviewer that changed any
of the three touched code: a protocol breach — discard its run and say so.

### 8c. Route findings

- **No blocking findings** → set `Review: clean`. The bucket is settled. List any `nit`
  findings for the user (do not fix them unasked); they feed `/validate-manifest`'s lesson
  harvest.
- **Blocking findings** → set `Review: fixing` and re-dispatch the fix to the bucket's
  **impl** worker via step 9 (the step-9 claim is the single place that increments
  `Review-rounds` — do not increment it here) with the finding IDs and text. The fix worker
  fixes, re-runs the acceptance checks, re-runs the suppression check, and pushes; then go
  back to 8b and re-review. At most **2** `Review-rounds`.
- **Dispute.** A fix worker MAY dispute a finding it judges a false positive via the
  `DISPUTED:` line of its report (step 6). Record each disputed finding `disputed` in the
  sidecar with its evidence; a disputed finding does not count as unresolved blocking, so one
  bad finding cannot burn both rounds. Surface disputes to the user.
- **Cap reached** (`Review-rounds` would exceed 2) with a finding still `open` and blocking
  → set `Review: capped` and `Status: failed`, put the unresolved finding IDs in `Notes`,
  and stop. Step 1 escalates a `failed` bucket to the user. Flag its `done` dependents for
  attention: they sit on code with an unresolved blocking finding, so surface them in the
  step 10 report (with the parent and the finding IDs) so the user can decide on a rebase or a
  hold.

A review authorizes synthesis, not coordinator file edits. Route fixes back to the
bucket's worker rather than editing the worktree yourself.

## 9. Re-dispatching to a bucket's worker

One mechanism covers every case where something decided after a bucket's initial
dispatch needs to reach its worker: a blocking finding from the independent review (8c), a
failed/missing impl report (8a), a validation fix, a change agreed in a parent-session
discussion with the user, or a cross-bucket dependency that surfaced late. Never edit the
worktree yourself from the
coordinator — route the change to the owning bucket's worker instead.

Before launching, claim the bucket by incrementing **exactly ONE** of the three counters,
never more:
- `Redispatches` — an impl verification re-dispatch (8a report missing/failed).
- `Review-rounds` — a fix for a blocking review finding (8c). Also set `Review: fixing`.
- `Fixes` — a validation fix (from `/validate-manifest`). A validation fix changes code, so
  also set `Review: pending` and `Review-rounds: 0` (a fresh review budget — the old review
  no longer covers the changed code).

Then write `Dispatch: pending` (Orca) or `Dispatch: —` (fallback) so the old, settled id is
not mistaken for the new worker, and then `Status: dispatched`. **Open a fresh `Attempt <n>`
block** in the sidecar (`state: dispatched`, `<n>` = highest + 1) and put that `<n>` in the
task spec — so a worker that dies before reporting leaves a `dispatched` block, never a stale
earlier success for resume to misread. A crash after this point is caught by the step 1
liveness check instead of starting a second worker over the first. Write the new `Dispatch:`
id as soon as it is known. (A reviewer re-dispatch does not open an Attempt block.)

A review-finding fix and a validation fix both go to the bucket's **impl** worker (the
`<bucket title>` task, `--agent claude`), not the reviewer. Its terminal was released at
acceptance (step 10), so use the fresh `--agent` form, never a terminal reuse.

State the change plainly — what changed and why — and append the step 6 protocol block
(the worker's protocol block already tells it not to improvise past what it's given). The
new worker gets a fresh `STATUS`/`PR`/`CHECKS` report, verified by step 8a again.
When that verification passes for a validation fix, set `Status: done` and
`Validated: pending`: the code changed, so the old verdict no longer stands.

**Propagate any code-changing parent fix to its dependents** — this applies to a **validation
fix AND a review-finding fix**, because both change the parent's code and a child stacked on
the old tip no longer sits on it. If the fixed bucket has `done` dependents, set their
`Validated` to `pending` and tell the user those branches need a rebase onto the fixed one.
(Leave each dependent's own `Review` as it is: the child's own diff has not changed until it
is rebased, so its review still covers its own code.) Stack-tip validation of a child that
lacks the parent's fix proves nothing.

When the verification passes for a **review-finding fix** (`Review: fixing`), do not mark
the review done here — go back to **8b** and re-review the updated PR. Only 8c sets
`Review: clean` (no blocking findings) or `Review: capped` (budget spent with a finding
still open).

- **Orca backend**: always pass the manifest's own `--run <Run:>` (without it a new coordinator
  gets a new Run, and the wait loop and step 10 never see the worker). `worker-start`
  creates the task from the spec, so no task id is needed. Write the change + protocol block to
  an absolute scratchpad file and pass it with `--spec-file`, never inline `--spec` (the
  protocol block carries backticked shell that an inline double-quoted arg would execute):
  `orca orchestration worker-start --run <runId> --spec-file <scratchpad spec file>
  --task-title "<bucket title>" --worktree <worktreeId>` plus either
  `--terminal <handle>` or `--agent claude --keep-open --model <m> --effort <e>`. Workers are started
  with `--keep-open` and released only after their report passes
  (`../../references/orca-backend.md`), so the terminal normally still exists: recover the
  handle with `worker-show --dispatch <id> --json`. If the start is refused or the
  terminal is gone (an exited worker, a resumed run), use the `--agent` form and a fresh
  terminal starts in the same worktree; `worker-release` the old dispatch first, since its
  terminal is not reused. When `Worktree:` holds a path (a bucket first run on the fallback
  backend), pass `--worktree path:<path>` instead of an id. A dispatch whose terminal was
  reused is superseded (see step 10).
- **Fallback backend**: start a new `Agent` the same way as the first dispatch
  (`../../references/fallback-backend.md`), pointed at the existing worktree path. A
  finished `Agent` cannot be sent a follow-up, so every re-dispatch is a new `Agent`.

## 10. Settle and report

Per settled worker, do exactly one thing before acking: reuse the terminal, retain
it (`worker-retain`), or release it (`worker-release`). Release is post-settlement
cleanup — an impl `worker_done` whose report **passed step 8a verification**, or a reviewer
whose findings have been recorded to the sidecar and routed (8c), authorizes it; nothing
else does. A rejected impl report keeps its terminal, because step 9 reuses it; a reviewer
terminal is always released once its findings are recorded (a fix re-dispatch starts a fresh
impl worker, step 9).

Ignore dispatch ids that are no longer any bucket's `Dispatch:` (superseded by a
re-dispatch on the same terminal; reusing a settled worker's terminal cancels its
automatic release). Workers started with `--keep-open` are not auto-released and are not
`reclaimable`, so also check `--terminal-state retained` the same way, and release what
you do not need. Do not end the turn while either returns other rows:

```bash
orca orchestration worker-list --run <runId> --terminal-state reclaimable --json \
  | jq -r '.result.workers[].dispatchId'
```

Run it again with `--terminal-state retained`.

Every bucket's `Status`, `PR`, and `Notes` should already be written (steps 4–5).
Confirm none is still `dispatched` without a reason, and none is `done` with a `Review`
still `pending`/`reviewing`/`fixing` without a reason (an interrupted review is a resume
item, not a finished state). Then overwrite the manifest's `## Handoff` section: one or two
lines of state and the exact next step. Overwrite, don't append — history lives in the
bucket fields and PRs, not in a growing log. An older manifest may have no `## Handoff`: add
one at the end of the file (`Updated`, `State`, `Next` lines, as `/tickets-to-manifest`
writes it) rather than skipping the step.

**If any bucket was appended after the step-1 snapshot** (a `pending` bucket this run never
dispatched because it was not in the snapshot), the `## Handoff` `Next:` line must say to
re-invoke `/implement-manifest <slug>` to pick them up.

Final report — one table, no narration:

| Bucket | Tickets | Status | PR | Review |
|--------|---------|--------|----|--------|

Status is the manifest value, or `blocked: <reason>` for a bucket never dispatched, or
`pending: appended mid-run` for a bucket appended after the step-1 snapshot. The `Review`
column (`clean`/`capped`/…) belongs in the report too.

Then state what needs the user: PRs to mark ready, blocking review findings (and any
`disputed` ones for the user to adjudicate), failed buckets, buckets `capped` with
unresolved findings, every blocked bucket with what unblocks it (the `Autonomous: no` ones
are waiting on the user), and **every `pre-existing` check attribution** — a bucket that
lands on a pre-existing base failure (`B2 lands on a pre-existing base failure: <names>`) is
worth knowing, like a suppression hit. Leave worktrees in place unless the user asks to
clean them up.

Close by pointing at **`/validate-manifest <slug>`** for the buckets left
`Validated: pending`, and say plainly that nothing beyond hermetic checks was
verified in this session.
