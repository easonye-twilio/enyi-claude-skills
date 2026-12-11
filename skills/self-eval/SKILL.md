---
name: self-eval
description: Draft the user's annual self-evaluation ("What went well?" and "What could have gone better / areas of opportunity next year?") grounded in Twilio Magic values, from a full year of evidence across GitHub PRs and local git history, Jira (via jira-inator), Slack conversations, and the private enyi-wins channel. Use when the user asks for a self-eval, self-review, self-assessment, annual review answers, "what did I accomplish this year", or growth areas for their own review.
---

# Self-Evaluation (Twilio Magic)

Drafts paste-ready answers for the two self-evaluation questions in the annual review form:

1. **What went well in <year>?** Impactful outcomes, the specific actions taken, the Twilio Magic values shown, and feedback received.
2. **What could have gone better in <year>? What are your areas of opportunity in <year+1>?** What could have been more impactful, what to do differently, and how to show the values more.

The reader is the user's manager, then calibration reviewers who do not know the projects, systems or people. The work here is **compression with provenance**: a year has hundreds of PRs, tickets and threads, and a good answer has five or six stories. Every claim must trace back to evidence you actually read.

## Inputs
- Optional: a review year or window. Default: January 1 of the current year through today (the form covers Jan 1 to Dec 31).
- Optional: pasted context (feedback received, notes, a brag doc). Treat it as primary evidence.
- Optional: direction such as "focus on the TAC work" or "don't mention X". Honor omissions strictly.

## Step 1: Gather evidence (research before writing)

Run the three sources below concurrently. Each writes its detail to the session scratchpad and returns a short summary, so a year of raw data never floods the main context.

### 1a. GitHub and local git (run inline)

```bash
<skill-dir>/scripts/collect.sh [--since YYYY-MM-DD] [--until YYYY-MM-DD] > <scratchpad>/self-eval-git.json
```

`<skill-dir>` is this skill's base directory, as an absolute path. Invoke the script directly, not through `bash`.

Inside the Bash sandbox, `gh` fails TLS verification (`tls: failed to verify certificate`), so run it with `dangerouslyDisableSandbox: true`. Check `errors` first: an error means GitHub was unreachable, not that there were no PRs. Say so rather than drafting from half the data.

The JSON is large (hundreds of PRs). Don't read it whole. Read `.stats` first, then slice it with `jq`:
- `prs_authored` (title, repo, created/closed, `days_open`, `merged`, `comments`): the spine of the year. Ticket keys in titles (e.g. `CCU-319`) join PRs to Jira.
- `prs_reviewed`: PRs by others that the user reviewed. That's We > Me evidence, and so are the repos reviewed outside the user's own.
- `commits_by_repo`: local commits, including work that never became a PR. Local clones are often sparse, so PRs are the stronger signal.
- Delivery signals: authored PRs closed unmerged, PRs with a high `days_open` or `comments`, and `reverts`.

### 1b. Jira (subagent, `model: sonnet`)

Brief a subagent to use `jira-inator:jira-search` (never the Atlassian Rovo MCP tools) and write its findings to `<scratchpad>/self-eval-jira.md`. Its final message is a summary of at most 15 lines, and it names that file. The brief asks for:
- `assignee = currentUser() AND resolved >= "<since>" AND resolved < "<until + 1 day>"`: delivered work. (A bare `<= "<until>"` means midnight at the start of that day, so it drops that day.) Group it by epic or parent, with summary, type, created and resolved dates.
- `assignee = currentUser() AND statusCategory != Done AND created < "<until + 1 day>"`: work still open at year end, and how long it has been open.
- `reporter = currentUser() AND created >= "<since>"`: bugs and follow-ups the user filed, which shows initiative and customer-zero findings.
- Delivery signals: tickets open far longer than their siblings, reopened tickets, and tickets carried across several sprints. Use `jira-inator:jira-query` on the few strongest candidates to confirm sprint history. Don't do this for every ticket.
- For each epic: a one-line plain description of what it is, taken from the epic's own description.

### 1c. Slack (subagent, `model: sonnet`)

The user's Slack ID is `U03RB2QHSV6`. Slack's `after:` is date-exclusive, so pass the day before `since`. Brief a subagent to write its findings to `<scratchpad>/self-eval-slack.md`, as dated entries with permalinks. Its final message is a summary of at most 15 lines, and it names that file. The brief asks for:

1. **The `enyi-wins` channel.** It's private, so find it with `slack_search_channels` (include private channels). Read the full history in the window with `slack_read_channel` (`oldest` = window start, as a Unix timestamp), follow `next_cursor` to the end, and open threads that have replies. The channel is a curated list of wins but it isn't complete, so treat it as a lead list, not the whole picture.
2. **Recognition from others.** Search for mentions of `<@U03RB2QHSV6>` combined with words such as `thank`, `thanks`, `kudos`, `shoutout`, `great`, `awesome`, `nice work`, `appreciate`, `lifesaver`, and read the threads behind the strongest hits. Record who said it (their role, if visible) and what it was for.
3. **The user's own milestone posts.** Search `from:<@U03RB2QHSV6>` with words such as `shipped`, `launched`, `released`, `merged`, `deployed`, `demo`, `root cause`, `fixed`, `incident`, `RFC`, `proposal`, `design doc`. Read the thread for context and outcome.
4. **Constructive feedback and friction.** Search messages to or about the user with words such as `feedback`, `next time`, `could you`, `concern`, `missed`, `delay`, `slipped`, `blocked`, `retro`, `postmortem`, `rollback`, `revert`. Keep only what is clearly about the user's own work.
5. If credentials, tokens or auth headers appear in what it reads, it reports where, without repeating them.

When the subagents finish, read their summaries first, then open the detail files only for the stories you plan to use.

## Step 2: Build the year's picture

1. **Cluster into projects.** Group PRs by repo and ticket key, attach the Jira epics, and attach the Slack and enyi-wins stories. Aim for 3 to 6 bodies of work, each with a plain-words description, the timeframe, the user's role, and the outcome.
2. **Pick the strongest stories:** delivered launches, root-cause debugging, cross-team escalations, design decisions, customer-impacting calls, mentoring and unblocking others, and tooling that made the team faster.
3. **Verify outcomes before claiming them.** State a result only when the evidence shows it: a merged PR, a resolved ticket, a Slack confirmation. If others built part of the result, credit the user's part only. Soften anything you can't confirm, for example "helped move X toward launch" rather than "launched X".
4. **Use numbers sparingly and only when they are true:** for example "reviewed 240+ PRs across 19 repos", taken straight from `.stats`. One or two numbers make the scale real. A list of stats reads as padding.
5. Never backfill work from memory of the repo or from guesses. If the evidence is thin, a shorter draft is the right result.

## Step 3: Map to Twilio Magic

Read `../../references/twilio-magic.md` (relative to this skill's base directory) for the five values.

**What went well:**
- Put each story under its **single strongest** value. Don't repeat stories across values.
- Include only values with a strong, concrete example. Four is fine, and five only if every one is earned.
- Order the values strongest first. Own the Outcome usually leads when there's a delivered result.
- Weave in feedback received (from Slack recognition or pasted context) where it backs up a story. The form asks for it.

**Areas of opportunity:** draw 2 to 3 areas from these sources, in this order of strength:
1. **Feedback in Slack:** constructive feedback others gave, or the user's own retros.
2. **Delivery signals:** slipped or carried-over tickets, long review cycles, reverts, PRs abandoned unmerged, work still open at year end.
3. **Value gaps:** a Twilio Magic value with thin evidence across the year.

Tie each area to the value it would strengthen. Prefer real patterns over one-offs, and leave out any area the evidence can't support. Write them as honest and forward-looking, not self-punishing.

## Step 4: Write it

Write in the first person ("I"), for a manager with no context. The form's rich-text box supports bold, so use bold value names as paragraph leads. Don't use headers or nested bullets inside an answer.

### Answer 1: What went well in <year>?
1. **Overview, 2–3 sentences.** Name the main bodies of work in plain words: what each is and who it serves. Add the user's role and one scale number if it's meaningful.
2. **One paragraph per value**, starting with the bold value name. Each paragraph tells one story in 2–4 sentences, about 50–90 words. The situation, action and result stay implicit, in plain sentences, and the paragraph ends with the result: what landed, what got fixed, who benefited. Add a short quote or paraphrase of feedback received where it fits.

### Answer 2: What could have gone better? Areas of opportunity in <year+1>
One paragraph per area (2–3 in total), starting with the bold value name. Each paragraph covers what happened, in one sentence without blaming anyone, then what I'd do differently, then one concrete plan for next year. A plan names a behavior you can check, such as "share a written design before starting cross-team work", not "communicate better".

### Writing rules (all required)
- **Zero-context reader.** Explain every system, acronym and codename in a few words the first time it appears.
- **Short.** Answer 1 is about 350–450 words and Answer 2 is about 150–250. No warm-up sentences. Cut ticket keys, PR numbers, flag names, error codes and exact times. Before finishing, cut every sentence the manager wouldn't miss.
- **Lead with impact, and name what changed.** "Improved onboarding" isn't enough: say what got easier and for whom.
- **Credit others honestly.** Name roles over names, and only where it adds credibility.
- Plain, confident, specific language. No hype words, no em-dash chains, and no "genuinely" or "truly". Confident is fine, but don't inflate.

### After the two answers
Add at most two lines, and only if needed: a claim you softened because it wasn't verified, a source that failed (e.g. "GitHub was unreachable, so PR work is missing"), or a credential-rotation warning. No research recap and no list of sources. Give the evidence behind a claim if the user asks.

Print to chat only. Don't write files outside the session scratchpad.

## Iteration
If the user pushes back ("too long", "that's not my biggest win", "what is X?", "add the Y project"), fix exactly that and return both answers in full, ready to paste. When asked where a claim came from, cite the evidence with links. If the user names a project that has no evidence, ask what happened rather than inventing details.

## Reference output (tone, length and structure)
A fictional example. Match its shape and plain language, not its content.

**What went well in 2026?**

This year I led the engineering side of self-serve checkout, which lets customers upgrade their plan without talking to sales. I also built internal tooling that cut our team's code review time. Across both, I merged 120+ pull requests and reviewed 200+ for teammates in six repos.

**Own the Outcome:** Two weeks before the checkout launch, plan upgrades started failing for about one in ten customers. I traced the cause to a pricing service owned by another team, worked with them on a fix, and added an alert so it couldn't happen silently again. Checkout shipped on time, and the product manager called out the save in the launch retro.

**We > Me:** When two new engineers joined mid-project, I paired with each of them in their first week and wrote the local setup guide we were missing. Both shipped their first change within days, and the guide is now the team's standard onboarding doc.

**Ask "What If?":** Our review process was slowing everyone down, so I built a tool that runs automated checks on each change before a human looks at it. The team adopted it, and reviewers now spend their time on design questions instead of style nits.

**Wear the Customers' Shoes:** Using checkout as a customer would, I found that failed payments left people stuck with no next step. I proposed a clearer retry flow, which product prioritized for the launch.

**What could have gone better in 2026? Areas of opportunity in 2027**

**No Shenanigans:** The invoice-payments work slipped a sprint because I raised a dependency risk later than I should have. In 2027 I'll flag cross-team dependencies in planning, and post a short weekly status on anything at risk.

**We > Me:** Most of my reviews stayed within my own team's repos. Next year I want to take on design reviews for the neighboring platform team, so I understand their constraints before our work overlaps.
