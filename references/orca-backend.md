# Orca backend

Detail for `implement-manifest` step 4. Read it only when step 3 picked Orca.

One Run for the whole manifest:

```bash
orca orchestration run-create --objective "<manifest slug>" --json \
  | jq -r '.result.run.id'
```

Write the id to the manifest's `Run:` header immediately:
`<plugin-root>/scripts/manifest.py set <manifest> manifest Run <id>`
(`manifest` as the bucket name addresses header fields; `<plugin-root>` is defined in
`implement-manifest/SKILL.md`).

**Always `jq`-filter orca output.** Raw receipts carry capability lists, prompt
metadata, and effect blocks you do not need; unfiltered they are the single largest
avoidable cost in this skill.

**Keep every `orca` command bare: `orca … | jq …` and nothing else.** Under the
Claude Code sandbox, the CLI can't see the Orca app's process, so it reports
`stale_bootstrap` and refuses to connect. Listing `orca:*` and `jq:*` in
`sandbox.excludedCommands` fixes this, but only when the whole command matches
those patterns. Adding a redirect (`2>/dev/null`), chaining with `&&`/`;`, or
piping to any tool other than `jq` puts the command back in the sandbox. Expect
`check --wait` to print keepalive heartbeats on stderr; they are harmless, so
don't redirect them away. If `orca status` returns `stale_bootstrap` while the
app is open, suspect this before deciding Orca is down.

`gh` and git remote commands are the opposite case from `orca`: `gh` and every git command
that talks to the remote (`fetch`, `push`, `ls-remote`) fail inside the sandbox with a TLS
error and need `dangerouslyDisableSandbox` (`implement-manifest` step 1). That includes
the PR lookups and `git fetch` calls the coordinator runs in this flow.

**Before the first dispatch, confirm the repo's own guardrails are live in a worker
session.** A repo may enforce constraints with `PreToolUse` hooks from its project
`.claude/settings.json` — those are the real defense against a worker coding around
a rule, and they are worth far more than any instruction in a task spec. A fresh
worktree is a new project directory, so verify the hooks actually fire there rather
than assuming they were inherited. If they are not active, say so before fanning
out: without them you are relying on worker compliance alone.

In `one-console` this is `PreToolUse → no-custom-styles.ts`, which refuses edits
that add custom styling to `console-app-modules/**/*.tsx`. It blocks only *added*
violations, so it will not fight unrelated work in legacy files.

For each bucket whose dependencies are satisfied, transition its ticket(s) to In
Progress (step 2), then **claim the bucket before creating anything**: write
`Dispatch: pending` (this marker means "Orca backend, id not yet recorded"; it also
replaces any id left from an earlier run), then `Status: dispatched`, with
`manifest.py set`. A coordinator that dies after the claim is caught by the resume check
(`implement-manifest` step 1) instead of dispatching the bucket twice. Then create the
worktree and dispatch:

```bash
# Worktree. --base-branch is the PR base from the manifest: main, or the parent
# bucket's branch when stacking.
orca worktree create --repo id:<repoId> --name <bucket-branch-name> \
  --branch <manifest branch> --base-branch <pr-base> --no-parent --json \
  | jq -c '{id:.result.worktree.id, branch:.result.worktree.branch}'

# Dispatch. Note: --setup is REJECTED on an existing worktree selector, so it is
# only ever passed at create time.
orca orchestration worker-start --run <runId> \
  --spec "<task spec, step 6>" \
  --task-title "<bucket title>" \
  --worktree "<worktreeId>" \
  --agent claude --keep-open --model <bucket model> --effort <bucket effort> --json \
  | jq -c '{task:.result.taskId, dispatch:.result.dispatchId, state:.result.state,
            agent:.result.launch.effective.agent, model:.result.launch.effective.model}'
```

Without `--branch`, Orca prefixes the git branch name and resume (which finds work by the
manifest's branch) would not find it. Check that the returned `branch` is the manifest's
(`refs/heads/<branch>`); a taken name gets a numeric suffix, so a mismatch is a stop
condition, not something to record. Compare `launch.effective` against what you requested. If they differ, say so —
never report a model from the requested arguments alone.

Write `Worktree:` as soon as the worktree exists (before `worker-start`) and `Dispatch:`
as soon as the dispatch id is returned. If the coordinator dies between the two, resume
finds the worker by its task title (`implement-manifest` step 1).

Launch the entire ready wave before waiting. Then one rolling wait:

```bash
orca orchestration check --wait --types "worker_done,escalation,question" \
  --timeout-ms 900000 --json \
  | jq -c '{delivery:.result.deliveryId, timedOut:.result.timedOut,
            msgs:[.result.messages[]|{from:.from_handle, type:.type,
                  subject:.subject, body:.body, payload:.payload}]}'
```

This loop is self-contained: a timeout or empty batch means keep calling `check
--wait` again, not end the turn. Do not wrap `/implement-manifest` in `/loop` —
that would end the turn and re-enter the skill from step 1 instead of resuming
this wait. The loop also carries reviewer `worker_done` messages (step 8b), so it runs
until every bucket is both impl-done and review-settled.

**The wait loop never rescans the manifest for appended buckets.** A `--append` run may add
`pending` buckets to the file at any time, but this coordinator works only from the bucket
snapshot taken at step 1; growing the loop to re-read the file would reintroduce the
two-writer staleness risk. Appended buckets are picked up by a re-invoke of
`/implement-manifest <slug>` after this run settles (step 10), not by this loop.

Process **every** message in the batch before acking:
- `question` → `orca orchestration reply --id <msgId> --body "<answer>" --json`
- `escalation` → decide, then reply, or mark the bucket `failed` and `worker-release` it
- `worker_done` → validate the payload's `taskId`/`dispatchId` against the bucket you
  expect. What you do next depends on which worker it was — read the bucket's `Review` field
  and the task title:

  **An impl or fix worker** (title `<bucket title>`, `Review` absent/`pending`/`fixing`):
  verify the impl report (step 8a). Then:
  - **Accepted (impl verified)** → write `Status: done`, `Review: pending`, `PR`, and `Notes`
    to the manifest (for a validation fix, also set `Validated: pending`; never reset
    `Redispatches`/`Fixes`/`Review-rounds`), write the `Attempt <n>` block to the sidecar
    (`reviews/<slug>.md`), transition its ticket(s) to In Review (step 2), and
    `orca orchestration worker-release --dispatch <id> --json` (the impl terminal is done;
    the reviewer is a new worker). Then **dispatch the reviewer** (below) — this is step 8b.
    A fix worker accepted this way goes back to review, not straight to clean.
  - **Rejected, attempts left** → re-dispatch (step 9) into the same terminal. Do not
    move the ticket and do not release: release removes the terminal step 9 reuses.
  - **Rejected, cap reached** → write `Status: failed` with the reason in `Notes` (and
    `Validated: unverified` if it was a validation fix), then release.

  **A reviewer** (title `<bucket title> — review`, `Review: reviewing`): record its findings
  to the sidecar and run the find-only HEAD/`headRefOid` check (step 8b), then route (step
  8c): no blocking → `Review: clean`; blocking → `Review: fixing`, `Review-rounds++`, and
  re-dispatch the fix to the impl worker (step 9) — a fresh `--agent claude` terminal, since
  the impl terminal was released. Either way `worker-release` the reviewer's dispatch once its
  findings are recorded.

### Dispatching the reviewer (step 8b)

The reviewer **reuses the bucket's `Dispatch:` slot** but is a new worker on its own
terminal. It runs on its own model family, so pass **no bucket `--model`** — let the agent's
default stand. Record the impl HEAD SHA and the PR `headRefOid` first (find-only check).
Write `Review: reviewing`, then `Dispatch: pending`, then start:

```bash
orca orchestration worker-start --run <runId> \
  --spec "<reviewer spec: the contents of ../../references/review-brief.md, with <pr-base>
           substituted; plus the bucket profile's `## Review standards` section inlined as
           text, or the literal `none` if the profile has no such section or no profile
           exists; plus the PR url and branch>" \
  --task-title "<bucket title> — review" \
  --worktree "<worktreeId>" \
  --agent codex --keep-open --json \
  | jq -c '{task:.result.taskId, dispatch:.result.dispatchId, state:.result.state,
            agent:.result.launch.effective.agent}'
```

Write the reviewer's `Dispatch:` id as soon as it returns. If `--agent codex` is unavailable
or refused, fall back to the tier-2/tier-3 reviewers in `../../references/fallback-backend.md`
(local `codex` CLI, then a fresh Claude `/deepreview-branch`). Report which family reviewed.

Ack, then wait again. A timeout or empty batch is a **checkpoint, not a failure** —
keep waiting. After three consecutive empty waits:

```bash
orca orchestration worker-list --run <runId> --include-remote --json \
  | jq -c '.result.workers[]|{dispatch:.dispatchId, liveness:.projection.liveness,
            next:.projection.nextAction}'
```

Act on `projection.nextAction` when it carries argv. Only positive proof of exit
(`exited` liveness, or a transcript whose last turn sent no `worker_done`)
authorizes stop or abandon — load the orchestration skill's `references/recovery-and-cleanup.md` (not a file in
this plugin) at that point via `orca skills get orchestration --reference ...`, not before.

When a wave settles, unblock dependents and dispatch the next wave.
