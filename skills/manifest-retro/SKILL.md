---
name: manifest-retro
description: >-
  Look back on a manifest run and propose improvements to the manifest machinery —
  profiles, the tickets/implement/validate skills, references, and scripts — never to
  the delivered code. Consumes the captured lessons file plus the final manifest state,
  classifies each struggle, and opens one PR with the fixes the user picks. Use when a
  run was harder than it should have been (repeated re-dispatches, wrong dependencies,
  validation misses, recurring review nits), or when the user invokes /manifest-retro.
  Proposes only — nothing changes until the user selects candidates.
---

# Manifest retro

Turns a manifest run's friction into guardrails. A bucket that thrashed, a dependency
that was wrong, a validation check that could not be reached, a nit the reviewer raised
three runs in a row — each is a signal that some part of the **machinery** let it happen.
Retro finds what, and proposes the fix.

**It changes the machinery, not the merged work.** A shipped bug or a struggling bucket
is not re-fixed here (that is `/deepreview-branch` and `/implement-manifest`). Retro asks what
in the profiles or skills allowed the struggle and proposes a check, a pointer, a
reviewer rule, or a skill-step fix — so the next run does not repeat it.

## When to run

User-invoked only — the flow never reaches for it. Run it after a run that was **harder
than it should have been**: a smooth run has little to teach. The strongest signals are
already in the manifest (`Redispatches`/`Fixes`/`Review-rounds` near cap, `Status: failed`,
`Validated: fail`, disputed plan-check findings). Run it per repo, periodically — not every
run — because roll-up into shared profiles/skills is a deliberate act.

## Outcome

One PR against the skills repo containing only the machinery edits the user picked, each
traced to a specific moment in the run; the promoted lessons marked `promoted: <PR#>` in
`~/.claude/manifests/<repo>/lessons.md` and any stale lessons pruned. Nothing in the
delivered code, the buckets' branches, or merged PRs is touched.

## 1. Gather the evidence

Take a manifest slug or path, resolved against `~/.claude/manifests/<repo-name>/`. Load it,
then read the signals of struggle — do not reflect from memory, read the record:

- **Counters:** any bucket with `Redispatches`/`Fixes` (and, where present, `Review-rounds`)
  above 0, and any that hit the cap. A bucket that thrashed is the loudest signal.
- **Terminal states:** `Status: failed`, `Validated: fail`, and every `unverified` with its
  reason — a check that could not be reached is a machinery gap, not just a miss.
- **`Notes`** (implement's unfixed nits and must-do follow-ups) and **`Evidence`** (validate's
  what-broke / what-could-not-be-reached).
- **Sidecars, where the companion recommendations landed:** `reviews/<slug>.md` findings (the
  independent-review sidecar), and `plancheck/<slug>.md` findings (the plan-check sidecar) — a
  plan-check finding the planner marked `disputed`
  that later proved real is a planner blind spot worth a skill fix.
- **The coordinator's session transcript** (the richest cold source — aihero's "session's own
  record"). The manifest records outcomes, not friction: dependency churn (step-9 rebases, a
  `Depends on:` edge added or removed mid-run — `Depends on:` is not a mutable field, so it is
  written nowhere else), repeated wrong turns, expensive dead ends. Resolve the run's transcript
  under `~/.claude/projects/<encoded-repo-path>/*.jsonl` and dispatch a **cheap subagent**
  (`model: haiku`, `sonnet` only if ambiguous) to mine struggle moments — summary only, so the
  transcript never enters this context. Everything it returns is still subject to the
  traceability rule below.
- **The accumulated `lessons.md`** — the at-the-moment capture written by `validate-manifest`
  step 6. This is the clean lesson source; the manifest fields above are for the struggles
  that were never captured as a lesson.
- The current session context too, if retro runs right after the flow.

**Traceability (hard rule).** Every candidate must trace to a specific moment: a bucket id, a
counter value, an `Evidence`/`Notes` line, a `lessons.md` `L<n>`, or a finding id. Discard
anything you cannot anchor to a moment — generic best practice is noise. If you find yourself
writing advice to satisfy a category rather than from the record, drop it.

## 2. Classify each struggle: mechanical or judgement

Before choosing a destination, decide what kind of thing the struggle is — this decides the
*form* of the fix, because **a check can fail and a sentence in a profile cannot.**

- **Mechanical** — a banned API, an import shape, a missing env prefix, a file-location rule,
  a format or lint gap, a check that was not wired into `Acceptance`. → becomes a
  **deterministic check**: a new hermetic `Acceptance` command in the profile (or, only when
  it genuinely cannot be a command, a `Constraints` worker-rule). If a check already exists but
  the bucket did not run it, the fix is to wire it in, not to invent a new one.
- **Judgement** — a design smell, a subtle correctness pattern, a review call no command can
  make. → becomes **reviewer-facing prose** in the profile's `## Review standards` section
  (reviewer-facing, distinct from `## Gotchas`, which holds validation/ops notes for
  `validate-manifest`). `deepreview-branch` reads this section when reviewing a bucket, so the
  rule reaches the reviewer directly. Do **not** bolt judgement rules onto every worker's task
  spec: the worker is under context pressure and gets the whole bucket verbatim; the reviewer
  gets a diff and attention. Standards belong to the reviewer, not the implementer.

## 3. Map to a destination

Each candidate names exactly one destination in the machinery:

1. **Planner/worker took long to find a fact the profile should state** → a navigation pointer
   or fact added to `profiles/<name>.md`.
2. **A mistake a hermetic check could have caught** (mechanical) → a new `Acceptance`/profile
   check, or wire in an existing one.
3. **`deepreview-branch` missed a judgement-call defect** → a rule in the profile
   `## Review standards` (the reviewer reads it). The first rule added to an empty section
   replaces its placeholder (see step 6).
4. **A SKILL.md step was ambiguous and caused a wrong action** → an edit to that skill's
   `SKILL.md` (`tickets-to-manifest`, `implement-manifest`, or `validate-manifest`).
5. **A `scripts/` gap** (`manifest.py`, `check-suppressions.sh`) → a script change.
6. **A profile section is wrong or stale** (wrong validation kind, a gotcha that no longer
   applies) → fix or delete it in the profile.
7. **A steering line is a no-op or misplaced** → a deletion candidate (the deletion test, not a
   verdict — propose removing it and see if anything misses it).
8. **A dependency or bucketing heuristic repeatedly produced bad splits** → a heuristic or
   `Guidance` edit in `tickets-to-manifest/SKILL.md`.

Prefer a check over prose, the profile over a skill edit, and a skill edit over anything that
would load into every session. Never propose adding to the repo's or the user's CLAUDE.md —
those load everywhere, dilute the rest, and go stale; a navigation pointer is the only thing
that belongs there, and even that is a last resort.

## 4. Anchor-check for staleness

Retro is the pruning pass the per-run skills cannot do (they see one run). For each `open`
lesson in `lessons.md` and each candidate you drafted, verify its concrete anchor (the file,
command, or flag it names) still exists in the repo. A missing anchor → mark the lesson
`stale`, do not propose it, and list it for pruning. Also check proposed checks you (or a prior
retro) added earlier: a check that now fires on unrelated code, or whose bug is gone, is a
removal candidate.

## 5. Rank and propose — stop here

Present the candidate list, **most-severe first** (a first draft, not a verdict — a quiet,
expensive miss may outrank a loud, cheap one; say which). Each candidate states:

- the moment it traces to (bucket / counter / evidence line / `L<n>` / finding id),
- its classification (mechanical | judgement) and destination,
- the exact edit, at diff level where possible.

Then **stop and let the user pick.** Nothing is written until the user selects candidates.
There is no auto-apply and no auto-hook. Tell the user to discard any candidate they cannot
trace to a moment and to treat the severity order as a draft.

## 6. Apply the picked candidates via one PR

Every destination (`profiles/`, `skills/`, `references/`, `scripts/`) lives in the plugin's
marketplace clone, which is **write-denied** — and even if it were not, the skills repo is
changed through PRs, never a commit to main. So:

- Get an explicit **"open the PR?"** confirmation first — picking candidates authorizes the
  edits, not the outward-facing push.
- Use `github-cli:gh-cli` (CLAUDE.md mandates `gh` for PRs; run it **unsandboxed** —
  `gh`/TLS fails under the sandbox). Create a **new feature branch**, then read each target
  file's **current contents from that branch ref on the remote** (`gh api`/`get_file_contents`
  at the branch) — **not** from the local marketplace clone, which only matches `origin/main`
  until the next `/plugin update` and may be behind. Apply the picked edits to that fresh
  content and commit per file (commit subject ≤50 chars, imperative; end the message with the
  `Co-Authored-By:` line).
- When the edit adds the **first** `- ` rule to a profile section that still holds its empty
  placeholder (`## Review standards`'s `_(No standards recorded yet.)_`, or a `## Gotchas`
  placeholder), **delete that placeholder line** in the same edit, so the section does not
  contradict itself.
- Open **one PR** with the repo's PR template (3-sentence summary paragraph, then bullets by
  destination each citing its traced moment), titled `retro(<repo>): machinery fixes from
  <slug>`, ending the body with the PR attribution line. Never write the clone directly; never
  commit to main.
- On the user's OK, mark each promoted lesson `promoted: <PR#>` in `lessons.md` (Write/Edit
  tool — the Bash sandbox cannot write under `~/.claude/manifests`) and delete the `stale` ones.
- Close by telling the user to review/merge the PR, then run `/plugin update` so the marketplace
  clone pulls the merged change and the next run sees it.

## Out of scope

- **Never edits delivered code, reopens PRs, or changes merged work** — that is
  `/deepreview-branch` and `/implement-manifest`.
- **Never auto-applies** and never adds judgement rules to a worker task spec or to any
  CLAUDE.md — judgement goes to the reviewer-facing profile `## Review standards`.
- **Not a memory system.** It does not store a narrative of what happened; it turns a struggle
  into a guardrail so the struggle cannot recur.
