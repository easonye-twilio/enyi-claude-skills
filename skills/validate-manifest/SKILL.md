---
name: validate-manifest
description: >-
  Verify implemented work against real, shared resources and record a verdict per
  bucket — a browser session, a local stack, API calls, a dev deploy, logs and
  metrics, or a manual phone test, depending on the repo's validation profile. Use
  when the user invokes /validate-manifest, or asks to validate, verify, smoke-test,
  browser-check, or check the deploy of work produced by /implement-manifest, or of a
  single branch or PR. Runs one shared resource at a time, serially.
---

# Validate manifest

Verification of implemented work against the real thing: a running app, a deployed
service, a live Twilio number. Hermetic checks already ran in the workers; this skill
owns everything that needs a shared resource.

This is deliberately a separate session from `/implement-manifest`. Validation output
is context-heavy, it gets re-run after review fixes and rebases, some of it has to
wait for real traffic, and a broken login or expired token should never be confused
with a failed implementation.

## Outcome

Every bucket that owes validation carries a recorded verdict — `pass`, `fail` with
what was wrong, `waiting` with the condition, or `unverified` with why — written back
into the manifest, with evidence per check. A verdict is never inferred from the diff;
it comes from something observed.

Safe failure: `unverified` is an honest, acceptable result. A guess is not.

## 1. Load the target and profile

Takes a manifest path or slug (`~/.claude/manifests/<repo-name>/`), or a branch or PR
with no manifest. Being usable outside the manifest flow is the point; this is the
skill you re-run after fixing review notes.

From a manifest, select a bucket only if its `Status` is `done` — a bucket that is
unimplemented, `dispatched`, `failed`, or waiting on the user (`Autonomous: no`) carries
`Validated: pending` from planning but has nothing to validate; list those and say why
they were skipped. Of the `done` buckets, select the ones with `Validated: pending`,
`waiting`, or `unverified`, plus any `pass` whose branch moved since: compare the
bucket's `Validated-at` SHA with `git rev-parse origin/<branch>` (after a
`git fetch`, run with `dangerouslyDisableSandbox`). If the fetch fails, stop and say so:
do not re-run passes (that can mean billable deploys or manual phone tests) because of a
network error. A branch missing from `origin` (a merged PR whose branch was deleted)
keeps its verdict. A `pass`
with no `Validated-at` is selected too, since nothing says what it covered. Skip `n/a`,
and skip a current `pass` unless the user asks for a re-run. If nothing is selected, say
so and stop.

**`gh` and every git command that talks to the remote (`fetch`, `push`, `ls-remote`) fail
inside the sandbox** (TLS certificate error): run them with `dangerouslyDisableSandbox`. A
failed call tells you nothing about the remote.

**Profile.** Use the manifest's `Profile:` header. If absent (older manifests, or no
manifest), match on the git remote's repo name, not the folder name (checkouts and
worktrees are named freely):
`basename -s .git "$(git remote get-url origin)"`. Split each profile's `Repos:` line on
commas, trim whitespace, and compare whole entries for equality — never substrings
(`twilio-agent-connect-python` is a prefix of `twilio-agent-connect-python-em`). Exactly
one match → that profile. No match, several, or no `origin` remote → ask the user which
profile applies; do not pick.
Profiles live at `../../profiles/<name>.md` relative to this skill's base directory. Read
only the one you need.

The user names none → do not guess how to boot an unfamiliar system. Mark every
selected bucket `unverified` ("no validation profile for <repo>"), and offer to draft
one with the user.

**Lessons (pre-warn).** After loading the profile, read
`~/.claude/manifests/<repo>/lessons.md` if it exists (a missing file is normal — just skip
this). It is read-only here; never edit it from step 1. Apply only `open`, non-`promoted:`,
non-`stale` records whose `kind:` is `gotcha` or `validation`, and anchor-check each before
applying by anchor type: a file-path anchor with `test -e`; an **executable-command** anchor
with `command -v`; a **flag or any other non-executable** anchor (e.g. `--worktree`) by grepping
the repo/skill text for it (`command -v --worktree` always fails, so never use it for a flag). A
record whose anchor no longer resolves is surfaced as stale ("lesson L<n> anchor <x> missing")
and **not** applied. Use the surviving ones to pre-warn — a known validation pitfall for this
repo, a resource that must be checked — not as checks in their own right.

**Checks.** Each bucket's `Validation:` field lists numbered checks (`V1`, `V2`, …),
each `auto`, `manual`, or `wait`. Older manifests have no `Validation:` field; for
those, and for a bare branch/PR, derive checks from the profile's validation kinds and
the diff, and label every one `(derived)` in the record and the report so nobody
mistakes them for checks agreed at planning time.

## 2. Preflight before anything boots

Run the profile's preflight first, all of it, before starting servers or deploying.
Check presence by name only — `[ -n "$VAR" ]`, `test -f`, `command -v`, an auth status
command. Never print a secret or read a `.env` file.

A failed preflight item makes every check that depends on it `unverified` with the
exact reason ("Harness MCP not authenticated"). Report those up front and run what
remains. Discovering a missing credential halfway through a deploy is the failure
this step exists to prevent.

## 3. One shared resource at a time

Check what is already running before starting a second instance, but reuse it only if
it serves the code under test. A dev server or Storybook on a known port may belong to
another checkout or commit, and validating against it gives a false pass. Find its
working directory (`lsof -a -p <pid> -d cwd`) and resolve its real path: servers
spawned by Nx or pnpm often sit in a subdirectory such as `apps/storybook`, so accept it
when that path is inside the bucket's worktree. If it is elsewhere, or you cannot tell, stop it (only if you started it) or ask the
user, rather than reusing it. Check out the tested commit at `origin/<branch>` (or confirm `git rev-parse HEAD` equals
it with a clean tree) and record that SHA as `Validated-at`; never stamp a SHA the checks
did not run on. Never parallelize this skill: concurrent logins invalidate each other, two deploys to
one environment race, and a shared Twilio number can only point at one webhook. The
resulting failures look like implementation bugs.

**Validate the stack tip.** Dependent buckets are stacked, so the tip of a stack
already contains every change beneath it — check it out and run all of their checks
in one pass. Independent buckets each need their own checkout, run serially. Before taking it, require `git merge-base --is-ancestor origin/<parent> origin/<tip>`
for every bucket below the tip: a tip that predates a parent's fix does not contain what
that parent's `Validated-at` would claim. If not, validate that bucket on its own, or
record it `unverified` ("needs rebase onto <parent>"). State the
tradeoff when you take it: a stack-tip pass proves the combination works, not that
each PR stands alone. Call that out for any bucket merging on its own schedule.

## 4. Run the checks

Follow the profile for how each validation kind is run and where its gotchas are.

- **`auto`** — run it, capture the evidence the profile names, compare against the
  check's expected result. Pass or fail is the comparison, not your impression.
- **`manual`** — the check needs a human (calling a phone number, approving a
  billable deploy). List exact steps, ask the user to perform them, and record what
  they report. Never mark a manual check `pass` on your own.
- **`wait`** — the check needs a condition that hasn't happened yet (real traffic, a
  deploy finishing, a burst window). Record the condition and set the bucket
  `Validated: waiting`. Do not poll or schedule; re-running this skill picks it up.

A bucket is `pass` only when every check passed; any `fail` makes it `fail`; otherwise
an outstanding `wait` makes it `waiting`, and anything that could not run makes it
`unverified`.

Evidence goes in `~/.claude/manifests/<repo-name>/<slug>/evidence/<bucket-id>/` under
a manifest — never in the working tree. `<bucket-id>` is the id in the bucket's heading
(`## Bucket A — …` → `A`; for a stack-tip pass, each bucket's evidence goes under its own
id). With no manifest, write it to the session scratchpad.

The Bash sandbox cannot write under `~/.claude/manifests` (`manifest.py set` included:
run it with `dangerouslyDisableSandbox` when it reports `Operation not permitted`).
Create text evidence files with the Write tool (file tools are not bound by it), pasting
the relevant, trimmed output. Binary evidence (screenshots) and bulky captures are saved in
the scratchpad, which is session-scoped, so copy them into the evidence directory with a
sandbox-disabled `cp` the user approves; until then a scratchpad path in `Evidence` is
temporary and the report says so.

**Teardown is part of the outcome.** Whatever the profile says to tear down, tear down
before recording the verdict. A resource left behind is a `fail` even if every check
passed.

The one exception, which overrides the profile's Teardown section, is a resource a `wait`
check still needs: tearing it down would destroy the thing being waited on. Do not tear it
down, and do not count it as a leftover `fail`. List what stays up (stack, environment,
webhook or number) in `Evidence` and in the report, and say that anything else needing
the same stack name, number or webhook is blocked until the wait settles. A later run reads
that list from `Evidence` before overwriting it, treats those resources as its own, and
tears them down once no `wait` needs them. A resource nothing is waiting on is torn down
as usual.

## 5. Record verdicts

Re-read the manifest, then edit only these lines of each bucket — never rewrite the
file, since another session may have changed it. Use
`<plugin-root>/scripts/manifest.py set <manifest> <bucket> <field> <value>` for each one
(`<plugin-root>` is the absolute path two directories above this skill's base directory); it edits a single field and leaves the rest alone:

```
- Validated: pass | fail | waiting | unverified
- Validated-at: <full SHA of the commit the checks actually ran on; in a stack-tip pass, each bucket's own origin/<branch> SHA, not the tip's>
- Evidence: V1 pass — <what was observed, path>; V2 fail — <what broke>; V3 unverified — <what could not be reached and why>; ...
```

**Never write `Notes`.** `/implement-manifest` keeps unfixed review nits and must-do
follow-ups there (a pre-deploy blocker, a synthetic to update), and `set` replaces the
whole field. What broke, what could not be reached, and every wait condition go in
`Evidence`, which this skill owns and overwrites on a re-run.

Then overwrite the manifest's `## Handoff` section: what was validated, what is
waiting and on what, what is still deployed, and the exact command to resume. An older
manifest may have none: add one at the end of the file (`Updated`, `State`, `Next` lines,
as `/tickets-to-manifest` writes it) rather than skipping the step.

For a `fail`, route the fix back to the bucket's branch rather than patching it here —
this session's job is the verdict, not the repair. Also set `Status: failed` on the bucket
that owns the failing check (in a stack-tip pass, the lowest bucket whose change causes
it, not the whole stack): that is the re-entry signal. In a stack-tip pass give `fail`
only to that owner; buckets above it get `Validated: unverified` ("blocked by <owner>"),
so `/implement-manifest` does not send them fix dispatches for a parent's failure. `/implement-manifest` re-dispatches a `failed`
bucket whose `Validated` is `fail` to its existing worktree, using `Evidence` as the
change, and on success returns it to `Status: done`, `Validated: pending` — which this
skill then selects again.

## 6. Report

One table: bucket, checks run, verdict, evidence path.

Then, plainly: what could not be verified and why, what is waiting and on what, and
which verdicts are judgments rather than tests (the profile says where no automated
oracle exists — browser `pass` in one-console, manual phone tests in tac-sdk).

**Harvest lessons.** This skill is the last to see a run, so it is where durable lessons are
captured for the next one. Scan this run's `Notes` (implement's unfixed nits and must-do
follow-ups) and `Evidence` (what broke, what could not be reached), and — if present —
`~/.claude/manifests/<repo>/reviews/<slug>.md` findings. Look for **patterns**, not one-off
follow-ups: a nit a reviewer raised across buckets, a validation failure that repeats, a
resource that keeps being unreachable. A single run's one-off is not a pattern and is not a
lesson.

**Propose each candidate to the user and write only on approval** — one run's nit isn't a
pattern, so nothing is written automatically. On approval, append each as an `L<n>` record to
`~/.claude/manifests/<repo>/lessons.md` using the **Write/Edit tool, not Bash** (the Bash
sandbox cannot write under `~/.claude/manifests`). If the file is missing, create it; otherwise
read it and append. `<n>` is one past the highest existing `L<n>`. New records are `status:
open`. Use exactly this record shape:

```
## L<n> — <one-line lesson>
- date: <YYYY-MM-DD>
- source: <slug> / <bucket> / <ticket or check id>   (Notes | Evidence | review-finding)
- anchor: <file path | command | flag that must still exist>
- kind: gotcha | constraint | acceptance | validation | review-standard
- status: open | promoted: <PR#> | stale
```

`/manifest-retro` later rolls `open` lessons into profiles/skills via a PR and marks them
`promoted:`; readers (`tickets-to-manifest` step 1b, this skill's step 1) skip `promoted:`
records so a promoted lesson is applied once, from the profile, never twice.

**Known gap.** This harvest runs only when the skill reaches step 6 with buckets selected. A
run where nothing is selected (every bucket `n/a` or already a current `pass`), a bare branch/PR
with no manifest and so no slug, or a run where `/validate-manifest` is simply never invoked,
captures no lessons. That is an accepted limitation, not a bug to work around here.
