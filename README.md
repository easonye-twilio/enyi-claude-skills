# enyi-claude-skills

Claude Code plugin with a ticket-to-PR workflow:

- `tickets-to-manifest` — turn Jira tickets into a dependency-ordered implementation manifest
- `implement-manifest` — execute a manifest across worktrees, one draft PR per bucket
- `validate-manifest` — verify implemented work against real resources (browser, local stack, deploy, logs), per repo profile
- `deepreview-branch` — deep review of a branch vs a base with three parallel reviewers, chat only; `--worktree <path>` reviews the branch checked out in another worktree
- `manifest-retro` — look back on a manifest run and open one PR with machinery fixes (profiles, skills, references, scripts) the user picks; never touches delivered code

Also included:

- `handoff` — write a handoff of the current session plus a kickoff prompt for a fresh one; honors "omit X" / "focus on Y" direction, `--auto` launches the new session via the Orca CLI with the same model and effort
- `standup` — daily standup digest from Jira, GitHub, Slack, git and calendar, written to the Obsidian daily note
- `screenshot-changes` — capture UI screenshots that demonstrate the current branch's changes
- `peer-feedback` — draft succinct, paste-ready peer feedback for a colleague by Twilio Magic values, from your own Slack interactions with them
- `self-eval` — draft your annual self-evaluation (what went well, areas of opportunity) by Twilio Magic values, from a year of GitHub, git, Jira, Slack and the enyi-wins channel

Validation profiles live in `profiles/<name>.md`, one per repo family. A profile lists
the repos it covers, their hermetic checks, validation kinds, preflight, gotchas, evidence,
and teardown. Add one when starting work in a repo no profile covers.

Two more directories ship with the skills:

- `scripts/` — deterministic helpers the skills call instead of spelling the work out in prose:
  `manifest.py` (`status`, and `set` to edit a single manifest field in place; stdlib Python 3)
  and `check-suppressions.sh` (fails if a branch adds suppressions matching a profile's
  `## Suppressions` globs and patterns).
- `references/` — detail a skill loads only when it needs it: the Orca and fallback
  execution backends, one-console UI routing, and the Twilio Magic values used by
  `peer-feedback` and `self-eval`.

Each profile's `## Suppressions` section lists `Globs:` and `Patterns:` (backtick-quoted
tokens; patterns are extended regexes) and the worker rule copied into task specs.

## Install

```sh
claude plugin marketplace add easonye-twilio/enyi-claude-skills
claude plugin install enyi-claude-skills@enyi-claude-skills
```

Skills are invoked as `/enyi-claude-skills:<skill-name>`.

## Update

```sh
claude plugin marketplace update enyi-claude-skills
claude plugin update enyi-claude-skills@enyi-claude-skills
```

Restart Claude Code to apply.

## Releasing changes

Bump `version` in `.claude-plugin/plugin.json` with every change you want installs
to pick up. `claude plugin update` compares versions only, so new commits under an
unchanged version report "already at the latest version".

## Local development

```sh
claude plugin marketplace add ~/dev/src/github.com/enyi-claude-skills
```
