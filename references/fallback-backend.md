# Fallback backend (no Orca)

Detail for `implement-manifest` step 5. Read it only when step 3 did not find Orca ready.

Same buckets, in-process. Transition ticket(s) to In Progress (step 2), then for each
ready bucket:

1. **Create the worktree yourself, from the PR base.** Do not use the `Agent` tool's
   `isolation: "worktree"`: it branches from the coordinator's HEAD with an auto-generated
   branch name, so a stacked bucket would not sit on its parent, and a later resume could
   not find the branch.

   Put worktrees inside the repo, in `.worktrees/`, so the sandbox lets workers write
   there (it only allows writes under the working directory). Keep them out of `git status`
   by adding `.worktrees/` to `.git/info/exclude`.

   ```bash
   git worktree prune                # forget worktrees whose directory was deleted
   git fetch origin <pr-base>        # needs dangerouslyDisableSandbox; stop if it fails
   git worktree add --no-track -b <branch> .worktrees/<branch with "/" replaced by "-"> origin/<pr-base>
   ```

   Run these from `git rev-parse --show-toplevel`, and write the exclude entry to
   `$(git rev-parse --git-common-dir)/info/exclude`. The worktrees are still visible to
   tools that ignore git excludes (in one-console, add `.worktrees` to `.nxignore`, or the
   project graph sees duplicate projects). Two branch names that differ only in `/` versus
   `-` would collide on the path; stop if the path exists for another branch.

   `--no-track` matters: without it the new branch's upstream is `origin/<pr-base>`, and a
   bare `git push` or `git pull` would target the base (`main`, or the parent bucket's
   branch). `<branch>` and `<pr-base>` come from the manifest; a stacked bucket's
   `<pr-base>` is its parent's branch, so start it only after the parent has pushed.

   If the branch already exists (a resumed run whose worktree was removed), never recreate
   it from the base. `git fetch origin <branch>` first (sandbox disabled; stop if it
   fails), then check `git show-ref --verify --quiet refs/heads/<branch>`: a local branch →
   `git worktree add <path> <branch>`; only on the remote →
   `git worktree add --no-track -b <branch> <path> origin/<branch>`. If both exist, use the
   one that is ahead. If neither the branch nor a worktree exists (a crash before the first
   push), this is a fresh first dispatch.
2. **Claim the bucket** before launching. Write `Worktree: <absolute path>` and
   `Dispatch: —` first (this clears any id or `pending` left from an earlier Orca run, or
   resume would treat the bucket as an Orca worker), and `Status: dispatched` last, so a
   crash mid-claim leaves the bucket `pending`. Use `manifest.py set`, see step 1. Then
   **open the `Attempt <n>` block** in the sidecar (`reviews/<slug>.md`) with
   `state: dispatched`, `<n>` one more than the highest already there; put that `<n>` in the
   task spec (step 6's `Attempt` line). Opening it at claim
   time (not when the result arrives) means a crash after the claim is caught by the resume
   check (step 1), which sees the `dispatched` block rather than a stale success.
3. **Dispatch with `Agent`, no `isolation`,** and set `model` explicitly per bucket. Start
   the prompt with the worktree contract, then the step 6 task spec:

   ```
   Agent(subagent_type: "general-purpose", model: "sonnet",
         description: "<bucket title>",
         prompt: "Your worktree is <absolute path>, on branch <branch>. Your working
                  directory is NOT that worktree. Run every shell command as
                  `cd <absolute path> && ...` (the directory does not persist between
                  calls), give file tools absolute paths inside it, and never touch any
                  other checkout. Push with `git push -u origin <branch>`, open the PR
                  with `gh pr create --head <branch> ...`, and run the suppression check
                  with the branch argument. `git fetch`, `git push` and `gh` fail inside
                  the sandbox (TLS error): run them with the sandbox disabled. You have no
                  `ask` command and no Orca: where the spec says to ask, or to send
                  `worker_done`, instead stop and end your message with `STATUS: failed
                  — needs decision: <question>`. You do NOT review your own code — a separate
                  find-only reviewer runs after you report. Tell any other sub-agent to run
                  git as `git -C <absolute path>` (it does not inherit your `cd`).\n\n
                  <same task spec as step 6>")
   ```

Launch an entire wave in one message so buckets run concurrently. As each result
arrives, verify the impl (step 8a). Then:
- **Verify passes** → write `Status: done`, `Review: pending`, `PR`, and `Notes`, **fill this
  dispatch's open `Attempt <n>` block** in the sidecar (`reviews/<slug>.md`) `state: succeeded`
  with the `STATUS`/`PR`/`CHECKS`, transition its tickets to In Review (step 2), and unblock
  dependents. Then run the independent review (below) before proceeding to the next wave.
- **Verify fails, or the `Agent` ended `STATUS: failed`** → **fill the open block**
  `state: rejected` (so resume does not read it as a success), then re-dispatch the fix via
  step 9 (which opens a fresh block), or, if the cap is reached, write `Status: failed` with
  the reason in `Notes`.

Task spec and PR handling are otherwise unchanged.

## Reviewer (steps 8b/8c, no Orca)

The worker does not review its own code (step 6). After an impl is verified, review its PR
find-only. **Snapshot** the branch HEAD SHA and the full `git status --porcelain` output
before you start, and after the review require each to **equal** its snapshot (find-only
enforcement by comparison — not an absolute clean-tree assertion, so a pre-existing untracked
or dirty file does not false-flag an innocent reviewer). Set `Review: reviewing`, then use the
first tier that works:

1. **Local `codex` CLI** (cross-family). **Never interpolate the brief into a double-quoted
   shell argument** — the brief and the profile's `## Review standards` text carry backticks
   and quotes, and the profile is repo-controlled, so an inline arg is a command-injection
   hole. Write the composed prompt to a scratchpad file and feed it on **stdin**:
   ```
   # build the prompt file (coordinator-side, Write tool): the contents of
   #   ../../references/review-brief.md with <pr-base> substituted, followed by the bucket
   #   profile's `## Review standards` section as literal text, or `none` if there is no such
   #   section or no profile. No shell interpolation of that text anywhere.
   cd <absolute worktree path> && codex exec -s read-only - < <prompt-file>
   ```
   Run this with `dangerouslyDisableSandbox` (the Claude Code sandbox blocks codex's own
   network/auth). `<prompt-file>` is an absolute scratchpad path **outside the worktree**, so
   it does not perturb the find-only snapshot and no fix worker's `git add -A` can commit it.
2. **A fresh find-only `Agent`** running `/deepreview-branch` (same family, last resort).
   Launch an `Agent` (not a coordinator call — that would pull the whole review transcript
   into the coordinator's context) whose prompt is to run
   `/enyi-claude-skills:deepreview-branch origin/<pr-base> --worktree <absolute path>` and
   return only the `FINDINGS:` line. Map its `critical`/`high` → `blocking`, `medium` → `nit`.
   (deepreview reads the profile's `## Review standards` itself; still tolerate its absence.)

Parse the reviewer's findings into the sidecar in the `F<n> blocking|nit` grammar, then route
(step 8c): no blocking → `Review: clean`; blocking → `Review: fixing` and re-dispatch the fix
to the bucket's impl worker as a new `Agent` via step 9 (which increments `Review-rounds` — do
not increment it here). Report which family reviewed.

**Limits.** A bucket's `Agent` does not survive a coordinator restart and writes no
`Dispatch:`, so a resumed run (step 1) treats it as not running and finds its work through
the branch, its worktree, and the PR. A finished `Agent` cannot be messaged; re-dispatch
(step 9) starts a new one in the same worktree. Run one coordinator per manifest: a
second session cannot see the first one's `Agent`s and would put two workers in one
worktree.
