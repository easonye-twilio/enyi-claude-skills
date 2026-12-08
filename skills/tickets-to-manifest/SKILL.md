---
name: tickets-to-manifest
description: >-
  Turn a set of Jira tickets into an implementation manifest: dependency-ordered
  PR buckets with per-bucket scope, branch base, and acceptance criteria. Use when
  the user invokes /tickets-to-manifest, hands over several ticket keys or URLs and
  asks how to sequence or split the work, or asks which tickets block which. Produces
  the manifest that /implement-manifest consumes. Planning only — writes no code.
---

# Tickets to manifest

Turns a pile of tickets into an execution plan: which work can run in parallel,
what blocks what, and how it buckets into PRs.

## Outcome

A manifest file at `~/.claude/manifests/<repo-name>/<slug>.md` whose buckets are
mutually consistent: every ticket appears in exactly one bucket, every declared
dependency points at a bucket defined earlier in the file, and every bucket's
acceptance and validation are numbered checks that can fail — each a command or
observation with an expected result. Nothing is implemented.

The turn also produces a **cold plan-check sidecar** at
`~/.claude/manifests/<repo-name>/plancheck/<slug>.md`: an independent reviewer reads the
written manifest for semantic defects (step 5b), and every finding gets a recorded fate
(`fixed` or `disputed`) before the gate. The turn ends with the manifest path, the
sidecar path, and an explicit approval ask — and step 6 **cannot ask until no finding is
fate-less**.

## Mode

Run in **auto mode**, not plan mode — the manifest is a written artifact and plan
mode blocks writes until exit. Safety comes from the approval gate at the end, not
from the mode.

**Invoked with `--append <slug>`?** This is mid-flight intake into an existing manifest:
run the planning steps for the **new tickets only**, as laid out in `## Append mode` below,
leaving every existing bucket untouched. The fresh-manifest path (steps 1–6) applies when
no `--append` is given.

## 1. Resolve the tickets

Accepts ticket keys (`MEMORY-123`), Jira URLs, or a mix. Strip URLs to keys.

Fetch each with `jira-inator:jira-query`. Pull summary, description, acceptance
criteria, story points, existing issue links, and current status. Existing
`Blocks`/`Relates` links are evidence — reconcile them against what you infer from
the code rather than trusting either alone.

Note any ticket already `Done` or already in progress on a branch; ask whether to
exclude it before you bucket.

## 1b. Pick the validation profile

Profiles live at `../../profiles/<name>.md` relative to this skill's base directory.
Use the one whose `Repos:` line has an entry exactly equal to the git remote's repo name
(`basename -s .git "$(git remote get-url origin)"`; never a substring match, and not the
folder name). Trim whitespace around entries. Ask on no match, several, or no `origin`
remote. Read it now: its hermetic
checks are what `Acceptance` is written from, and its validation kinds are what
`Validation` is written from. Record it in the manifest's `Profile:` header. Rules the
profile's hermetic section states for every command (e.g. a required env prefix, "read the
repo's CLAUDE.md first") go verbatim into each bucket's `Constraints`, and into the
`Acceptance` commands where they apply: workers get the manifest text verbatim and
`/implement-manifest` adds nothing at dispatch.

No matching profile → say so, and offer to draft one with the user before bucketing.
Without one, `Acceptance` falls back to the repo's CI commands, `Validation` is
`none`, and `Validated` stays `pending`. `/validate-manifest` selects `pending`
buckets, finds no profile, and records each as `unverified` with the reason — so the
gap is reported downstream instead of silently skipped.

**Also read the profile's `## Review standards` section** (reviewer-facing judgement
rules, distinct from `## Gotchas`). Tolerate its absence — a new section starts empty,
and a no-profile repo has none at all. Standards that shape *how code must be written*
(not just how it is reviewed) go verbatim into each affected bucket's `Constraints`, so
workers meet them before review; the rest are surfaced to the user at step 6.

**Then read `~/.claude/manifests/<repo-name>/lessons.md`** with the Read tool (a missing
file means no lessons yet — carry on). It accumulates per-repo lessons from past runs.
Apply only entries with `status: open`; **skip any `promoted:` entry** (already in the
profile — applying it again double-applies it) and any `stale` entry. Before applying an
`open` lesson, **anchor-check** it: confirm its `anchor:` still exists (the file path is
present, or the command/flag is still found via `rg`). A lesson whose anchor is gone is
**surfaced at step 6 as stale, not applied** — do not write `stale` back (you are a
reader; `/validate-manifest` and `/manifest-retro` own the file). Map an applied lesson
by its `kind` to where it lands when authoring a bucket:

- `constraint` → the bucket's `Constraints`
- `acceptance` → an `Acceptance` check
- `validation` → a `Validation` check
- `gotcha` → `Constraints` (worker-facing) or surfaced at step 6 (ops-facing)
- `review-standard` → surfaced at step 6 (the profile's `## Review standards` is its home;
  `/manifest-retro` promotes it there)

## 2. Explore in parallel (token-efficient)

Fan out read-only subagents, one per ticket, to answer only: *which files and
modules does this ticket touch?* Set `model` explicitly — this is enumeration, not
reasoning:

```
Agent(subagent_type: "Explore", model: "haiku",
      description: "Scope MEMORY-123",
      prompt: "<ticket summary + description>. Find the files, components, and
               modules this change would touch in <repo>. Search breadth: medium.
               Report ONLY: a file/dir list, the public API surface involved, and
               existing tests covering it. No recommendations, no code, under 200 words.")
```

Launch all of them in a single message so they run concurrently. The point is that
their search output never enters your context — only the file lists come back.

Reserve `sonnet` for a ticket whose scope is genuinely ambiguous. Do not use opus
here; scoping is not the deliverable.

## 2b. Check for repo-provided implementation guidance

Some repos ship skills that own how a change is built. Look in
`.claude/skills/` for one matching each bucket's kind. Do not hardcode skill
names — discover them, and record what you found.

If a bucket's work is covered by such a skill, the worker must be routed through
it rather than improvising. Record the exact invocation in the manifest's
`Guidance:` field.

**In `one-console`, for any page or UI bucket**, read
`../../references/one-console-ui-routing.md` (relative to this skill's base directory)
before classifying it. It covers routing to `/implement-page`, the interactive gates an
unattended worker cannot clear, and the design-system gap analysis that decides
`Autonomous: yes` vs `no`.

## 3. Derive the dependency graph

Two buckets conflict if they touch the same files, or if one introduces a symbol,
migration, or API the other consumes. File overlap alone is the strongest signal
and comes straight from step 2.

Encode **only real ordering**. A dependency you add "to be safe" serializes work
for no benefit. Prefer wide parallel waves over chains; flag any chain deeper than
3 as a decomposition smell worth revisiting with the user.

## 4. Bucket into PRs

**The bucket is the unit of dispatch and the unit of PR.** One bucket → one
worktree → one worker → one draft PR. Consolidation is decided here, at planning
time, not cleaned up afterward.

Bucket by review coherence, not ticket count:
- Small tickets touching the same module → one bucket, one PR.
- A ticket large enough to stand alone → its own bucket.
- Never split one ticket across buckets. If a ticket genuinely needs two PRs, say
  so and offer to split the ticket itself via `jira-inator:jira-subtask-manager`.

Consult `pr-optimizer:analyze` on any bucket that looks oversized rather than
eyeballing it. Do not reimplement split heuristics.

**Dependent buckets stack.** A bucket that depends on bucket A bases its branch on
A's branch, and its PR targets A's branch — not `main`. Record both.

Assign a model per bucket: `sonnet`/`high` by default; `opus` only where the
reasoning is the hard part (subtle refactors, concurrency, security-sensitive
paths). Justify any opus assignment in one clause.

## 5. Write the manifest

Path: `~/.claude/manifests/<repo-name>/<slug>.md`. Repo *name*, not path — so it
resolves identically from the main checkout and from any worktree. Create the
directory if absent. This lives outside the repo deliberately: no gitignore
management, no risk of committing it.

```markdown
# Manifest: <slug>
Repo: <repo-name>
Profile: <profile name>
Base: main
Created: <YYYY-MM-DD>
Tickets: MEMORY-123, MEMORY-124, MEMORY-130
Run: —

## Bucket A — <PR title>
- Tickets: MEMORY-123, MEMORY-124
- Depends on: none
- Branch: <user>/<slug>-a
- PR base: main
- Model: sonnet / high
- Autonomous: yes
- Guidance: /implement-page <figma-url>
- Target: <exact files, dirs, or modules in scope>
- Change: <the concrete result to produce>
- Constraints: <invariants, do-not-touch boundaries, repo lint rules>
- Acceptance:
  - A1: `<command>` → <expected result>  (covers MEMORY-123 AC1)
  - A2: `<command>` → <expected result>  (covers MEMORY-124 AC2)
- Mutation-check: no
- Judgment: <items a reviewer decides, not a command — or "none">
- Validation:
  - V1 (auto): <observation> → <expected result>  (covers MEMORY-123 AC3)
  - V2 (manual): <steps for the user> → <expected result>
  - V3 (wait): <condition> then <observation> → <expected result>
- Architecture: <pre-approved Step 1.5 decisions — page structure, route URLs,
  data-layer reuse, reuse-vs-write. Omit when Guidance is none.>
- Status: pending
- Worktree: —
- Dispatch: —
- PR: —
- Review: pending
- Review-rounds: 0
- Notes: —
- Validated: pending
- Evidence: —

## Bucket B — <PR title>
- Tickets: MEMORY-130
- Depends on: Bucket A
- Branch: <user>/<slug>-b
- PR base: <user>/<slug>-a
- Model: opus / high  (subtle: <one-clause reason>)
- ...

## Handoff
- Updated: <YYYY-MM-DD>
- State: <one or two lines>
- Next: <the exact command or step to resume>
```

Field values are passed to workers verbatim, so never put `#` comments inside them.
`Guidance` is `none` when no repo skill applies. `Mutation-check` is `yes` or `no`.
`Validated` is `pending`, or `n/a` when a profile exists and the bucket has no `Validation`
checks. With no profile, `Validation: none` means "not planned", not "nothing to validate":
`Validated` stays `pending`.

**Every check must be able to fail.** A check is a command or observation plus the
result that counts as passing — an exit code, a test name that must pass, a value
that must appear. "Tests pass" is not a check; "`go test ./services/x/...` exits 0
and includes `TestSingleFlightCoalesces`" is. Each ticket acceptance criterion maps to
at least one A- or V-check; say which in `(covers …)`. An AC with no check is a gap
to raise at step 6, not to paper over.

**`Acceptance` must be hermetic** — the profile's hermetic checks, plus tests that
prove the change. Never write acceptance a worker cannot reach: no Storybook, no dev
server, no browser, no authenticated session, no deploy, no E2E. Those need shared
resources and belong in `Validation`, which `/validate-manifest` runs serially. An
acceptance check that says "verify visually in Storybook" is a bucket that can never
self-report success.

**`Validation`** checks come from the profile's validation kinds. Mark each `auto`
(the skill runs it), `manual` (a human must — calling a number, approving a billable
deploy), or `wait` (needs real traffic or a deploy to land). A bucket with nothing
user-visible or deployable has no `Validation` and is `Validated: n/a` (profile present only; see step 1b for the no-profile case).

**`Judgment`** holds what no command can decide — "reviewer judges the benchmark
delta", "second-engineer review", open design questions. Keeping them here keeps
`Acceptance` falsifiable instead of diluting it. It is not part of the worker's task
spec: step 6 surfaces every non-`none` item to the user, who owns the decision at PR
review.

**`Mutation-check: yes`** makes the worker break the code each new test covers,
watch the test fail, then restore it. It costs worker time, so set it where a test
that passes vacuously would be expensive — concurrency, security-sensitive paths,
anything hard to observe later.

`Target` / `Change` / `Constraints` / `Acceptance` are the task-spec contract —
they become the worker's prompt verbatim, so vagueness here is vagueness there.
"Update the frontend" is a failure; "Replace moment.js with date-fns in
`libs/common-frontend/src/utils/date.ts`, preserving output format" is not.

`Run`, `Status`, `Worktree`, `Dispatch`, `PR`, `Review`, `Review-rounds`, `Notes`,
`Validated`, `Evidence`, and `## Handoff` are mutable — the implement and validate
skills write them as they go so any run can resume. `/implement-manifest` owns `Review`
(`pending|reviewing|fixing|clean|capped`) and `Review-rounds` (an integer): set them to
`pending` / `0` in the template and do not touch them again.

Two sidecar trees sit beside the manifest, each in its own **subdir** so the flat
`*.md` manifest-listing glob in implement/validate never picks them up:
`~/.claude/manifests/<repo-name>/plancheck/<slug>.md` (this skill's cold plan-check,
step 5b) and `~/.claude/manifests/<repo-name>/reviews/<slug>.md`
(`/implement-manifest`'s per-bucket review findings).

## 5b. Cold plan-check

An independent reviewer cold-reads the written manifest for semantic defects before the
human gate. It has not seen your reasoning or the step-2 Explore outputs — give it the
code, not your conclusion.

**Dump the raw ticket text** (summary + description + acceptance criteria for every
ticket, as fetched in step 1) with the **Write tool** to an absolute path in the session
scratchpad — pin it as `<scratchpad>/plancheck-<slug>-tickets.txt`, where `<scratchpad>`
is the session scratchpad directory named in the environment. The reviewer cannot call
Jira, so without this it cannot check AC coverage. Pass this absolute path to the reviewer
as the ticket-text input below.

**Tier 1 — local codex, cross-family.** From the repo root, run `codex exec -s read-only`
with a prompt that references these absolute paths: the brief
(`<plugin-root>/references/plancheck-brief.md`, where `<plugin-root>` is two directories
above this skill's base directory), the written manifest, the profile (or the literal
`none`), and the ticket-text file — four inputs for a fresh run, plus the existing-buckets
file as a **fifth input in append mode** (see `## Append mode` step 5.2). Codex reads the
repo as its working directory. Pass the
prompt on stdin (`codex exec -s read-only -` with the prompt piped in) so path length is
never an issue. Run it with `dangerouslyDisableSandbox` (codex needs the SSH agent /
network) and an **explicit long Bash timeout** (e.g. 600000 ms) — the default two minutes
will kill a repo-wide cold read and trigger the fallback for no real reason.

**Detecting success.** A run succeeded only if codex's **final-message output** contains a
line that **starts with `FINDINGS:`** (anchored — `^FINDINGS:`). Parse codex's final
message only, never the whole transcript: the brief itself contains literal `FINDINGS:`
lines inside fenced examples, so a codex run that echoes or transcribes the brief would
make a FAILED run look successful if you grepped the transcript. `codex exec` prints its
final message last; read that, not the streamed steps.

**Tier 2 — fallback, fresh opus subagent.** Codex failure = a nonzero exit, a timeout, or
a final message with no line matching `^FINDINGS:`. Then dispatch a fresh
`general-purpose` subagent on `model: opus` (review is the deliverable — CLAUDE.md's
subagent-model rule), cold: give it the same inputs as tier 1 — the brief, the manifest,
the profile, and the ticket-text file (absolute paths), plus the existing-buckets file in
append mode — and repo read access, never your reasoning or the Explore outputs. Ask it to
return the `FINDINGS:` block as its final message, and apply
the same `^FINDINGS:` final-message check to it.

**If both tiers fail** (neither final message has a line matching `^FINDINGS:`), do not
treat the absence of findings as a clean read — that is the clean-vs-failed confusion the
`FINDINGS: none` case exists to prevent. Write the sidecar pass with `family: none —
plan-check failed: <reason>` and no findings, and let step 6 report the failure plainly.

**Record findings and fates in the sidecar** at
`~/.claude/manifests/<repo-name>/plancheck/<slug>.md` with the **Write/Edit tool** (the
Bash sandbox cannot write under `~/.claude/manifests`). Create the `plancheck/` subdir if
absent. The file holds one **pass heading** per plan-check run (the fresh run, then one
per `--append` run), each carrying its own `date`, `mode`, and `family` — a later pass may
use a different family. **Always write the pass heading** — on a `FINDINGS: none` read and
on a both-tiers-fail too — so step 6 always has a sidecar path and a family to cite (the
Outcome promises a sidecar every turn). Findings nest under their pass heading as `### F<n>`.
Shape:

```markdown
# Plan-check: <slug>

## Fresh pass <YYYY-MM-DD>
- mode: fresh
- family: codex | opus-subagent | none

### F1 — blocking — <description>
- evidence: <file:line | ticket quote | manifest quote>
- fate: fixed | disputed
- note: <what you changed, or why you dispute it>
```

`mode:` is `fresh` for the original creating run and `append` for an `--append` pass.
`family: none` records a both-tiers-fail pass (no findings under it). Findings are numbered
fresh (`F1`, `F2`, …) **within each pass**.

Then resolve every finding — none may stay fate-less:

- **You MAY fix** a finding you agree with: edit the manifest and record `fate: fixed`
  with the change. Fixing your own plan is fine — find-never-fix binds the *reviewer*, not
  you. A `FINDINGS: none` read leaves nothing to resolve.
- **You MAY NOT reject** a finding yourself (that is self-inspection). A finding you
  disagree with is recorded `fate: disputed` with a one-line reason and goes to the **user
  at step 6** — the user owns the call.
- **One pass, no re-check loop.** A fix is not re-reviewed; the user sees the final
  manifest at step 6 regardless.

**After any fix, re-check the step-5 invariants.** A dependency-edge fix can force a
bucket reorder so every `Depends on:` still points at a bucket defined earlier.

Record which family actually reviewed (for the step-6 report).

## 6. Stop and ask

Report: bucket count, the wave structure (what runs in parallel, what waits), total
story points, and the manifest path. Call out **non-autonomous buckets separately**
with their reason — those need the user in the loop and will not be dispatched.

List every bucket's `Judgment` items that are not `none` — nothing automated reads
them, so the user must agree to own them now.

List any ticket AC with no covering check, and every `manual` or `wait` validation
check — those are the user's time later, so they should agree to them now.

Where a bucket carries an `Architecture:` block, surface it for approval now. This
is the one chance to catch a wrong architectural call before a worker builds on it;
the worker will treat the block as settled.

**Surface the cold plan-check (step 5b).** State which family reviewed, the sidecar path,
and the count of findings fixed. List every `disputed` finding with the reviewer's
evidence and your one-line reason — the user adjudicates each. If both reviewer tiers
failed (`family: none`), say so plainly — the manifest was **not** cold-read — rather than
reporting a clean read. Also list any lesson surfaced as **stale** in step 1b (anchor
gone), so the user can prune it.

**The approval ask is blocked until no plan-check finding is fate-less** — every finding
must be `fixed` or `disputed` first.

Then ask for approval before any implementation. Do not chain into
`/implement-manifest` on your own.

Offer to write the inferred dependencies back to Jira as issue links
(`jira-inator:jira-ticket-linker`) — useful when the plan should be visible to the
team, skippable when it's a local working plan.

## Append mode (`--append <slug>`)

New tickets arrive while a run is in flight. `--append <slug>` scopes **only** the new
tickets, computes their dependencies against the existing manifest, and inserts new
`pending` buckets — without touching any existing bucket. One manifest, no babysitting.

**Pickup is a re-invoke, not a growing wait loop.** `/implement-manifest` parses buckets
once at step 1 and works from that snapshot, so appended buckets are invisible to a
running coordinator. That is deliberate: rescanning the file mid-run reintroduces the
two-writer / stale-snapshot risk. After the current wave settles and the coordinator's
turn ends, the user re-invokes `/implement-manifest <slug>`, whose resume re-parses the
whole file and dispatches the new `pending` wave into the **same** Orca `Run:`.

### 1. Resolve and scope the new tickets

Resolve the new ticket keys as in step 1. **Drop any ticket already present in the
header `Tickets:` line** — it is already bucketed. Fetch the rest from Jira.

Reuse the profile named in the manifest's `Profile:` header (do **not** re-match it), and
read `~/.claude/manifests/<repo-name>/lessons.md` and the profile's `## Review standards`
section exactly as step 1b does — the new buckets need the same hermetic `Constraints` /
`Acceptance`, lessons, and standards as fresh ones.

### 2. Explore only the new tickets

Run step-2 Explore subagents for the **new tickets only**. Existing buckets are **not**
re-explored. To catch a new ticket consuming a symbol/API an existing bucket introduces
(step-3's non-file signal), pass the existing buckets' `Target` and `Change` lines into
each new ticket's Explore prompt and ask it to flag consumption.

### 3. Recompute dependencies

- **new → existing:** computed from the existing buckets' already-recorded `Target` /
  `Change` lines (no re-exploration) plus the consumption flags from step 2.
- **new → new:** computed in full among the appended tickets.
- **Topologically order the new buckets among themselves** before insertion, and
  **continue the existing bucket-letter sequence** (if the manifest ends at `C`, the new
  ones are `D`, `E`, …).

**Refuse an existing → new prerequisite.** New buckets insert at the end (before
`## Handoff`), so a new → existing dep always points earlier, and new → new deps point
earlier after the topo sort. But a new bucket that must be a *prerequisite of an existing
bucket* cannot be expressed without editing the existing bucket's deps forward — that is a
**re-plan, not an append**. Detect it and **escalate to the user**; do not force it.

### 4. Overlap triage (new ticket overlaps a `dispatched`/`done` bucket)

**STACK is the default.** The new bucket `Depends on:` the overlapping bucket, with
`PR base:` that bucket's branch (or, if its PR is already `MERGED`, that bucket's own
`PR base:` — check with `gh pr view <pr> --json state`). A stack is a pure append: it
touches no existing bucket's fields, and existing step-1 blocking + the step-9 rebase rule
already cover it.

- **Fold-in is only *offered*, never written by `--append`.** Folding a ticket into an
  existing bucket rewrites that bucket's `Tickets`/`Change`/`Target`/`Acceptance`
  (multi-line, not mutable), and step 1 would never re-enter a `done` bucket to act on it.
  So `--append` only offers fold-in as an alternative; the user then performs it inside a
  coordinator session as a step-9 "change agreed in parent-session discussion".
- **Wait is the precondition for fold-in**, applicable only while the overlapping bucket
  is still `dispatched` (you cannot re-dispatch a live worker; it must settle first).
- **PR/review coherence decides whether fold-in is offered at all** — the same axis step 4
  buckets on. Same-PR surface + reopenable (not merged) bucket → offer fold-in;
  separable change or merged bucket → stack is the only option. Stack stays the default
  in every case.

### 5. Draft, plan-check, approve — then insert

1. **Draft the new buckets in the scratchpad** (not the live manifest). Apply step 2b
   (repo-provided guidance → `Guidance:`), the step-4 bucketing and per-bucket model
   rules, and the step-5 field rules to the new tickets. Use the step-5 template, so each
   drafted bucket carries `Review: pending` and `Review-rounds: 0` — the insert is a pure
   copy and adds no fields.
2. **Cold plan-check the new buckets** (step 5b), scoped to the drafts. Append mode passes
   a **fifth input**: write the existing buckets' `Target`/`Change` lines with the Write
   tool to `<scratchpad>/plancheck-<slug>-existing.txt` (same scratchpad convention as the
   ticket-text file) and pass that absolute path to the reviewer as the fifth input, so it
   can check new → existing edges. Append its findings to the **same**
   `plancheck/<slug>.md` sidecar under a new `## Append pass <YYYY-MM-DD>` heading with
   `mode: append` and its own `family:`, findings nested as `### F<n>` numbered fresh within
   the pass. **Plan-check fixes edit the scratchpad draft, never the live manifest** — an
   unlocked Write there would race the coordinator. A finding that implicates an *existing*
   bucket cannot be fixed by `--append`; dispute it, or escalate as a re-plan.
3. **Run the step-6 approval BEFORE the insert.** Fresh mode writes then asks, but an
   unapproved `pending` bucket in a live manifest could be dispatched by any resume. So
   append mode drafts → approves → *then* inserts. The approval ask ends the turn; the
   insert happens on the user's yes.
4. **Insert via `manifest.py append`** — one call per bucket, in topo order:

   ```
   python3 <plugin-root>/scripts/manifest.py append <manifest> <bucket-md-file>
   ```

   (`<plugin-root>` is two directories above this skill's base directory.) This is a
   lock-safe subcommand: under the same `flock` the coordinator's `set` uses, it inserts
   the bucket section immediately before the first `## Handoff` (EOF if none) and merges
   the bucket's ticket keys into the header `Tickets:` line — so **do not edit `Tickets:`
   yourself**. It refuses a duplicate bucket heading and a ticket key already in the
   header. Stop on the first failure and report what landed. Run it with
   `dangerouslyDisableSandbox` if it reports `Operation not permitted`.

**`--append` never writes `## Handoff`** (step 10 of `/implement-manifest` would clobber
it). Close by telling the user to **re-invoke `/implement-manifest <slug>` after the
current wave settles** to pick up the new buckets.
