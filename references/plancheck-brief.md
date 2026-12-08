# Cold plan-check brief

A portable, self-contained brief for an independent reviewer that cold-reads a
written manifest for semantic defects before the approval gate. `tickets-to-manifest`
step 5b hands this file to the reviewer (a `codex exec -s read-only` run, or a fresh
`general-purpose` opus subagent on fallback). The reviewer has not seen the planner's
reasoning or the step-2 Explore outputs — only the inputs below and the repository.

You **find, you do not fix**. Make no edits. Report findings only.

## Inputs (absolute paths, given in the invocation)

1. **The manifest** — the written plan. In append mode this is the scratchpad draft of
   the *new* buckets only; the invocation then also gives the existing buckets' `Target`
   and `Change` lines as context (so you can check new→existing dependency edges), but
   your findings are about the new buckets.
2. **The profile** — the validation profile, or the literal `none`. A repo with no
   matching profile is legal. All five checks still apply when the profile is `none`;
   there is simply no profile to cross-check the hermetic commands against.
3. **The raw ticket text** — dumped to a file, because you cannot call Jira. Acceptance
   coverage is checked against this text.
4. **Repo read access** — the repository is your working directory. Read the real code;
   the dependency graph in the manifest was built from file-lists, not from reading the
   code, so this is where its errors show.

## Scope — five semantic checks only

Check nothing else. Each finding must cite concrete evidence: a `file:line` from the
repo, or a direct quote from the ticket text or the manifest.

1. **Dependency edges wrong.** A `Depends on:` edge the code does not justify (spurious),
   or a missing edge — one bucket consumes a symbol, migration, type, or API that another
   bucket introduces, with no edge between them. This is the main point: deps came from
   file-lists, so read the code to confirm them.
2. **Acceptance coverage gaps.** A ticket acceptance criterion (from the raw ticket text)
   with no covering `A`- or `V`-check in its bucket.
3. **`Target` misses.** A file the change must touch to meet its `Change`, that the
   bucket's `Target` omits.
4. **Checks that can't fail or aren't hermetic.** An `Acceptance` check with no
   falsifiable expected result ("tests pass"), or one that needs a shared resource (dev
   server, browser, auth session, deploy, E2E) and so belongs in `Validation`, not
   `Acceptance`.
5. **Wrong `Architecture:` calls.** An `Architecture:` decision the real code contradicts
   (a route that already exists, a data layer that can't be reused as stated, a
   reuse-vs-write call the code refutes).

## Severity

- **blocking** — a defect a worker would build on and get wrong: a **missing** dependency
  edge, an uncovered AC, a `Target` miss, a non-hermetic acceptance check, an acceptance
  check that **cannot fail** (a `tests pass`-style no-op with no falsifiable expected
  result), a refuted architecture call. A **spurious** edge is also blocking when it
  changes a `PR base:` (the stacked branch would sit on the wrong parent).
- **nit** — a real but minor issue that would not derail the build: imprecise wording, or
  a **spurious** edge that only costs a little parallelism (does not change a `PR base:`).

## Output grammar

Emit exactly one `FINDINGS:` marker, then one line per finding, numbered `F1`, `F2`, …
in sequence:

```
FINDINGS:
F1 blocking <description> (<file:line | ticket quote | manifest quote>)
F2 nit <description> (<file:line | ticket quote | manifest quote>)
```

A finding with no `file:line` and no quote is not reported — drop it. If the read is
clean, emit exactly:

```
FINDINGS: none
```

so a clean read is never confused with a run that failed to produce output.
