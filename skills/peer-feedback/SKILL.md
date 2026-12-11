---
name: peer-feedback
description: Draft succinct, paste-ready peer feedback for a Twilio colleague, organized by Twilio Magic values and based only on the user's own Slack interactions with that person since Jan 1 2026 (DMs, group DMs, shared threads) plus any pasted context. Use when the user asks for peer feedback, review input, or "what did X do well" for a coworker.
---

# Peer Feedback (Twilio Magic)

Writes peer feedback the user can paste straight into a review text box for the peer's **manager**. That manager does not know the projects, systems or people involved.

## Inputs
- The peer's name or Slack handle (required).
- Optional: pasted DMs, threads or notes. Treat these as primary evidence along with Slack search.
- Time window: **January 1, 2026 through today**, unless the user names a different one. Apply it to every search and read below (`after:2026-01-01`, or `oldest` set to the Jan 1 2026 Unix timestamp, 1767225600).

## Scope: only work done with the user
The feedback covers only what the user saw firsthand while working with the peer. Evidence counts only if it comes from:
- a 1:1 DM between them,
- a group DM that includes both of them, or
- a channel thread where **both** of them posted,

or from context the user pasted. Leave out the peer's other work, even if it's impressive, such as their solo PRs, on-call, or projects the user wasn't part of.

## Step 1: Gather ALL shared evidence (research before writing)
Be exhaustive within that scope. Collect every conversation between the user and the peer in the window before writing anything.

1. Resolve the peer with `slack_search_users` to get their user ID.
2. **Read the full 1:1 DM history.**
   - Find the DM channel ID by searching `with:<@PEER> after:2026-01-01` with `channel_types: "im"`. The DM channel ID starts with `D`.
   - Read the whole channel with `slack_read_channel` (`oldest` = window start). Follow `next_cursor` until no more pages are left, and don't stop at the first page.
   - Open every DM thread that has replies with `slack_read_thread`.
3. **Read all group DMs that include both people.**
   - Search `with:<@PEER> with:<@USER> after:2026-01-01` with `channel_types: "mpim"`.
   - For each group DM found, read the full history in the window with `slack_read_channel` and follow its threads.
4. **Read all channel threads where both participated.**
   - Search `from:<@PEER> with:<@USER> after:2026-01-01` and `from:<@USER> with:<@PEER> after:2026-01-01` with `channel_types: "public_channel,private_channel"`.
   - Page through every result page, then read each distinct thread in full with `slack_read_thread`.
5. Combine everything with any context the user pasted. Drop duplicates, and order the material by date. Throw out anything outside the scope above. From what's left, pick the strongest stories: demos, root-cause debugging, cross-team escalations, design decisions, customer-impacting calls.
6. **Verify outcomes before claiming them.** When a shared story ends in an open question, like "brought in product to explore X", you may search for what happened next to confirm the result. The story itself has to be one the user was part of. Only state results that Slack confirms. If someone else built the final solution, credit the peer for their part and not the whole thing. Soften any claim the evidence doesn't confirm, for example "gave a customer a better path" rather than "unblocked a customer".
7. If credentials, tokens or auth headers appear in the evidence, tell the user in one line that they should be rotated. Never repeat them.

## Step 2: Map evidence to Twilio Magic
The five values. "Customer" includes internal teams.
- **Wear the Customers' Shoes:** finds the real need behind an ask, acts as customer zero by using our own products, connects feedback into themes, measures success by the value customers actually get, and avoids promises we can't keep.
- **Ask "What If?":** curiosity leads, embraces change, turns uncertainty into possibility, and doesn't stop at "not supported".
- **Own the Outcome:** does what they say, is accountable for results, sets high standards, clears their own blockers, and sees things through to done.
- **We > Me:** puts the team's success first, unblocks others, debates openly, then commits and executes.
- **No Shenanigans:** transparent, candid and respectful. Raises risks early, admits what they don't know, and does the right thing.

Rules:
- Put each story under its **single strongest** value. Don't repeat stories.
- **Only include values with a strong, concrete example.** Leave out weak ones rather than forcing them. It's fine to end up with 3–4 values, and mentioning which value was left out is optional.
- Order the values strongest first. Usually Own the Outcome leads when there's a delivered result.

## Step 3: Write it
The output has two parts, in this order:

1. **Projects we worked on together.** This answers "What project(s) or body of work did you work on with this person?" in **1–2 sentences**. Name the project or projects in plain words: what each is and what it does. You can add the rough timeframe and the peer's role. Only include work from the shared evidence. No list of tasks.
2. **What they did well.** One short paragraph per value, following the rules below. Don't repeat project context the overview already gave.

Values format: one short paragraph per value, starting with the bold value name. No headers, bullets, or separate S/T/A/R labels. STAR stays **implicit**: situation, action, result, in plain sentences.

Writing rules, all required:
- **Write for a manager with zero context.** Explain every system or acronym in a few words the first time, e.g. "the payments side of our new self-serve checkout". Never write "the X changes", "the options" or "the summary issue" without saying what X is.
- **Keep it short. This is the most important rule.**
  - Each value gets **one story in 2–3 sentences**, about 100–150 words in total.
  - No warm-up sentences like "X was a great partner" or "X focused on the customer". Start with what they did.
  - Don't stack examples: pick the single best one.
  - Cut small technical details like IDs, flag names, error codes, file names and exact times. Keep only the one detail that makes the impact concrete, such as "worked late to hit the launch date".
  - Before you finish, cut every sentence the manager wouldn't miss.
- **Lead with impact.** End each paragraph with the result: what landed, what got fixed, who benefited.
- **Name what changed.** If you say feedback "led to improvements", say what they were in plain words, or rephrase so the claim stays accurate without jargon.
- Name other people only when it adds credibility (e.g. "worked with the product manager"). Use roles over names where possible.
- Plain, warm, specific language. No hype words, no em-dash chains, and no "genuinely" or "truly".
- Don't write in first person about the user's own mistakes unless the user asks.

After the feedback, add one line at most, and only if needed: a claim you softened because it wasn't verified, or a credential warning. No sources, no recap of your research, no offer menu.

## Iteration
If the user pushes back ("too long", "assumes context", "what is X?"), fix exactly that and return the full revised text ready to paste. When the user asks what a phrase refers to, cite the evidence. If the evidence is thin, suggest plainer wording that stays accurate.

## Reference output (target tone, length and structure)
A fictional example. Match its length, structure and plain language, not its content. Don't go longer than this.

**Projects we worked on together:** From March to October, Alex and I built self-serve checkout, which lets customers upgrade their plan without talking to sales. Alex owned payments, and I owned the account side.

**What they did well:**

**Own the Outcome:** When upgrades were failing days before launch, Alex tracked down the cause across two teams and fixed it, so checkout shipped on time.

**We > Me:** During joint testing, Alex unblocked me quickly and set me up to test on my own. The setup problems their team reported led to fixes that made onboarding easier for every new team.

**Wear the Customers' Shoes:** Alex pushed back on a shortcut that would have shown customers the wrong price. They also laid out our failed-payment options by customer impact, which helped product decide.

**Ask "What If?":** When our system couldn't support invoice payments, Alex didn't stop at "not supported." They worked with the product manager on a fix, which opened self-serve to our largest customers.
