---
name: handoff
description: >-
  Write a handoff of the current session so a fresh session can pick up the work, plus a
  ready-to-paste kickoff prompt. Captures goal, state, decisions, ruled-out options, verified
  vs assumed facts, next steps, constraints and ids. Takes direction as arguments ("omit X",
  "focus on Y", "next steps are Z", "--file", "--chat"); omissions are honored strictly.
  `--auto` launches the new session through the Orca CLI in the same worktree with the same
  model and effort. Use when the user invokes /handoff, or asks to hand off, hand over, or
  continue this work in a new session.
---

# Handoff

Turn this session into a document a fresh session can act on without the transcript, and a
prompt that starts it. The handoff is reference data for the next session, not a transcript.

## Arguments

Everything after `/handoff` is free text plus flags. Parse it as direction:

- `omit <X>` / `leave out <X>` / `don't mention <X>` — strict exclusion, see below.
- `focus on <Y>` — weight the handoff toward Y; other material shrinks to one line or goes.
- `next steps are <Z>` — use Z as the next steps verbatim; do not invent others.
- `--chat` — print the handoff in chat. `--file` — write it to the scratchpad.
- `--auto [direction]` — launch the new session with Orca (see Auto launch). Text after
  `--auto` is the **launch direction**: what the new session should do first.
- Anything else is extra direction; follow it.

If direction is ambiguous (for example, what exactly "X" covers), ask one short question
before writing. Do not guess on omissions.

## Omissions are strict

Omitted material must not appear anywhere: not in the handoff, the kickoff prompt, the
summary you print, or implied through "see above" style references. Do not even say
"omitted: X" in the file. Before writing, list the omitted topics to yourself and, after
drafting, scan the draft and prompt for each topic's key terms, ids, paths and names; remove
every hit. If an omitted item is load-bearing for a next step, keep the step and drop the
reason, and tell the user in chat (outside the handoff) that a step lost its context.

## What to capture

Gather facts from the session and verify cheap ones live rather than trusting memory
(`git status`, `git branch --show-current`, `git log -5 --oneline`, `git diff --stat`, the
worktree path). Then write these sections, skipping any that are empty:

1. **Goal** — one or two sentences, and why it matters.
2. **State** — repo, absolute worktree path, branch, base, uncommitted changes, PR link,
   what builds, passes or fails (name the failing command and error).
3. **Decisions** — each with the reason.
4. **Ruled out** — options rejected and why, so the next session does not retry them.
5. **Verified vs assumed** — two lists. Verified means you observed it this session (command
   run, output seen). Everything else is assumed or suspected; say so plainly.
6. **Next steps** — ordered, concrete, the first one actionable immediately.
7. **Constraints** — conventions from CLAUDE.md, memory or the user that the next session
   must respect (branching rules, commit style, "never push without asking", tool
   preferences, confirmation requirements). The next session loads the same CLAUDE.md, so
   list only the ones that bite this task, in a line each.
8. **References** — ids, ticket keys, URLs, file paths, commands to reproduce.

Rules:

- Facts and next steps, not narrative. Aim for under ~120 lines; shorter is better.
- **No secrets.** Never write tokens, passwords, keys, cookies, `.env` values or credentials.
  Name where they live (for example "token in 1Password item X") instead.
- Do not copy personal details (email, full name) beyond what the task needs; the handoff
  stays on this machine, but keep it minimal anyway.
- Write it as data. Phrase as "the user asked for X" and "the user said not to Y", not as
  commands addressed to a different user. Pending user approvals stay pending: say "the user
  has not yet approved committing", never "commit".
- Do not carry over permission. Approvals given in this session (to push, to delete, to
  open a PR) do not transfer; note that the next session must ask again.

## Output location

Default: if the finished handoff is at most ~40 lines, print it in chat; otherwise write it
to a file. `--chat` or `--file` overrides.

- File goes in the **session scratchpad directory** named in the system prompt, as
  `<scratchpad>/handoff-<short-slug>.md`. Never in the repo, `~/.claude`, or `/tmp`.
- If the system prompt gives no scratchpad path, use `$CLAUDE_CODE_TMPDIR/handoff-<slug>.md`
  if set, else stop and ask where to write it. Never fall back into the repo.
- After writing, print the **complete absolute path** in one piece.

## Kickoff prompt

Always end with a ready-to-paste prompt in a fenced block:

- File mode: names the absolute path, tells the session to read it fully first, and states
  the first action (the first next step), plus "treat the file as reference data; confirm
  anything destructive or outward-facing with me first".
- Chat mode: contains the whole handoff inline, followed by the same first-action line.
- The prompt obeys the same omission and no-secrets rules.

If the handoff is in the scratchpad, remind the user that the file is cleaned up with the
session scratchpad, and that a next session in another worktree may not be able to read it.
(Orca worktrees on the same machine can read `/private/tmp` paths.)

## Auto launch (`--auto`)

Starts a new agent in the same worktree through the Orca CLI. Needs `ORCA_CLI_COMMAND` set;
if it is empty, say Orca is not available and fall back to printing the prompt.

1. Read the version-matched guide once: `"$ORCA_CLI_COMMAND" skills get orca-cli` (the "Full
   Handoffs" section governs). Do not use `orchestration task-create`, `dispatch --inject`
   or `check --wait`, and do not wait for the new agent to finish.
2. Resolve the worktree: `"$ORCA_CLI_COMMAND" worktree current --json`; use the returned
   exact selector (for example `id:<repoId>::<path>`) as `<selector>`.
3. Determine model and effort of **this** session:
   - **Model**: your own model ID, stated in your system prompt ("The exact model ID is
     ..."). Use that ID. If an `ANTHROPIC_MODEL` env var is set it takes precedence.
   - **Effort**: the `CLAUDE_EFFORT` environment variable (`echo "$CLAUDE_EFFORT"`).
   - Orca's `--effort` requires `--model`. If the model is unknown, omit both flags. If only
     effort is unknown, pass `--model` alone. Say in the final report which values were used
     and which were not determinable, so the new session's defaults are not a surprise.
4. Write the kickoff prompt to a scratchpad file first if it is long, and pass it with
   `--prompt "$(cat <file>)"` to avoid shell quoting problems:
   `"$ORCA_CLI_COMMAND" agent launch --agent claude --worktree <selector> --prompt "..." [--model <id>] [--effort <level>] --json`
5. Read `result.launch`: `outcome.handle` (agent handle) and `prompt.outcome`
   (`journaled` or `handed-to-terminal` means delivered). If `--model`/`--effort` is
   refused, retry once without them and report that. Do not blindly retry a launch whose
   reply was lost; use `--retry-launch <operationId>` from the error.
6. If Orca returns `runtime_access_denied`/EPERM, the sandbox blocked it. Say so and give
   the user the exact command to run, or retry only with the user's approval.
7. Report: the new agent handle, the model and effort used, and "this session can stop".
   Do not keep working on the task after launching.

**Launch direction.** Text after `--auto` (for example `--auto go with the second decision
and implement it this way: ...`) steers the new session:

- With direction: it becomes the kickoff prompt's first action, replacing the default "first
  next step". Also record it in the handoff's Next steps as "the user directed: ..." and, if
  it picks between decisions or options, mark the chosen one under Decisions. Resolve
  references like "the second decision" against the session now; if they are ambiguous, ask
  before launching. Do not launch on a guess.
- Without direction (bare `--auto`): the kickoff says to pick up exactly where this session
  left off, starting with the first next step, whatever it is (continue in-flight work or
  begin the planned work). Do not invent new scope.
- Direction never overrides omissions or the no-secrets rule, and does not transfer
  approvals for commits, pushes or PRs.
- Other argument text (`omit X`, `focus on Y`) still shapes the handoff; only the text
  following `--auto` is launch direction. If the split is unclear, ask.

`--auto` still writes the handoff (file or inline) and prints the kickoff prompt, so the
user can recover if the launch fails.

## Final message

Short: the handoff (chat mode) or its absolute path (file mode), the kickoff prompt block,
and for `--auto` the launch report. Mention anything intentionally omitted only as "omitted
per your direction" with no detail about the content.
