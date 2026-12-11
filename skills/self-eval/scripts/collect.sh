#!/usr/bin/env bash
# Collects the deterministic half of a self-evaluation: a year of local git
# commits grouped by repo, and GitHub PRs authored and reviewed in the window.
# Emits a single JSON object on stdout. Jira and Slack are left to the model,
# since those live behind skills and MCP tools rather than the shell.
#
# Usage: collect.sh [--since YYYY-MM-DD] [--until YYYY-MM-DD]
# Defaults to January 1 of the current year through today.

set -uo pipefail

GH_LOGIN="easonye-twilio"
GIT_AUTHOR_MATCH="easonye"
REPO_GLOBS=("$HOME/dev/src/github.com/"*/* "$HOME/dev/wt/"*)
SUBJECTS_PER_REPO=80
PR_LIMIT=1000

since="$(date +%Y)-01-01"
until_date=$(date +%Y-%m-%d)
while [ $# -gt 0 ]; do
  if [ "$1" = "--since" ] && [ -n "${2:-}" ]; then
    since="$2"; shift 2
  elif [ "$1" = "--until" ] && [ -n "${2:-}" ]; then
    until_date="$2"; shift 2
  else
    echo "unknown argument: $1" >&2; exit 2
  fi
done

# --- Local git commits -----------------------------------------------------
# Every checkout and worktree, all branches, since plenty of work never
# becomes a PR. The author is a substring match because the configured email
# differs between segmentio and twilio repos.
raw_commits="[]"
for repo in "${REPO_GLOBS[@]}"; do
  if [ ! -e "$repo/.git" ]; then continue; fi
  name=$(basename "$repo")
  commits=$(git -C "$repo" log --all --no-merges \
    --author="$GIT_AUTHOR_MATCH" \
    --since="$since 00:00" --until="$until_date 23:59" \
    --date=short \
    --format='%h%x1f%ad%x1f%s%x1e' 2>/dev/null)
  if [ -z "$commits" ]; then continue; fi
  repo_json=$(printf '%s' "$commits" | tr '\036' '\n' | grep -v '^$' |
    jq -R -s --arg repo "$name" '
      split("\n") | map(select(length > 0)) | map(split("")) |
      map({repo: $repo, sha: .[0], date: .[1], subject: .[2]})
    ')
  raw_commits=$(jq -n --argjson a "$raw_commits" --argjson b "$repo_json" '$a + $b')
done

# Worktrees share history with their parent checkout, so deduplicate by sha
# before grouping. A worktree's directory name is not the repo name, so group
# under the first name the sha was seen with (checkouts are scanned first).
commits_by_repo=$(printf '%s' "$raw_commits" | jq --argjson cap "$SUBJECTS_PER_REPO" '
  unique_by(.sha) | group_by(.repo) | map(
    sort_by(.date) as $c | {
      repo: $c[0].repo,
      count: ($c | length),
      first_date: $c[0].date,
      last_date: $c[-1].date,
      reverts: [$c[] | select(.subject | test("^Revert"; "i")) | {sha, date, subject}],
      subjects_truncated: (($c | length) > $cap),
      subjects: ($c | reverse | .[:$cap] | map({sha, date, subject}))
    }) | sort_by(-.count)')

# --- GitHub PR activity ----------------------------------------------------
# A failed search is recorded in "errors" rather than becoming an empty list:
# an empty list reads as "no PRs this year" once it reaches the draft.
GH_FIELDS="number,title,url,state,repository,createdAt,closedAt,commentsCount,isDraft,author"

gh_search() {
  local out rc
  out=$(gh search prs "$@" --limit "$PR_LIMIT" --json "$GH_FIELDS" 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ] && printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1; then
    printf '%s' "$out" | jq '{ok: true, data: ., error: null}'
  else
    printf '%s' "$out" | tr '\n' ' ' | cut -c1-300 | jq -R -s '{ok: false, data: [], error: .}'
  fi
}

window="$since..$until_date"
env_authored=$(gh_search --author "$GH_LOGIN" --created "$window")
env_merged=$(gh_search --author "$GH_LOGIN" --merged-at "$window")
env_reviewed=$(gh_search --reviewed-by "$GH_LOGIN" --updated "$window")

errors=$(jq -n --argjson a "$env_authored" --argjson m "$env_merged" --argjson r "$env_reviewed" '
  [{source: "github:authored"} + $a, {source: "github:merged"} + $m, {source: "github:reviewed"} + $r]
  | map(select(.ok == false) | {source, error})')

# Days open is a rough review-cycle signal; it is null for PRs still open.
# gh reports an open PR's closedAt as the zero time (0001-01-01), not null.
shape='map(
  (if (.closedAt // "") | startswith("0001") or . == "" then null else .closedAt end) as $closed |
  {
  number, title, url, state, isDraft,
  repo: .repository.nameWithOwner,
  author: .author.login,
  created: (.createdAt | .[:10]),
  closed: (if $closed then ($closed | .[:10]) else null end),
  days_open: (if $closed then
    ((($closed | .[:19] + "Z" | fromdateiso8601) - (.createdAt | .[:19] + "Z" | fromdateiso8601)) / 86400 | floor)
    else null end),
  comments: .commentsCount
})'

merged_urls=$(printf '%s' "$env_merged" | jq '[.data[].url]')
prs_authored=$(printf '%s' "$env_authored" | jq --argjson merged "$merged_urls" "
  .data | $shape | map(. + {merged: (.url as \$u | \$merged | index(\$u) != null)})
  | sort_by(.created)")

own_urls=$(printf '%s' "$prs_authored" | jq '[.[].url]')
# --updated matches any activity in the window, including someone else's
# comment on a PR reviewed last year. Keeping only PRs created in the window
# makes the count a safe lower bound, since it may be quoted in a review.
prs_reviewed=$(printf '%s' "$env_reviewed" | jq --argjson own "$own_urls" --arg since "$since" "
  .data | map(select(.url as \$u | \$own | index(\$u) | not)) | $shape
  | map(select(.created >= \$since)) | sort_by(.created)")

stats=$(jq -n --argjson c "$commits_by_repo" --argjson a "$prs_authored" --argjson r "$prs_reviewed" '{
  commits: ([$c[].count] | add // 0),
  repos_committed_to: ($c | length),
  prs_authored: ($a | length),
  prs_merged: ([$a[] | select(.merged)] | length),
  prs_closed_unmerged: ([$a[] | select(.state == "closed" and (.merged | not))] | length),
  prs_open: ([$a[] | select(.state == "open")] | length),
  median_days_to_close: ([$a[] | select(.days_open != null) | .days_open] | sort |
    if length == 0 then null else .[length / 2 | floor] end),
  prs_reviewed: ($r | length),
  prs_authored_by_repo: ($a | group_by(.repo) | map({repo: .[0].repo, count: length}) | sort_by(-.count)),
  prs_reviewed_by_repo: ($r | group_by(.repo) | map({repo: .[0].repo, count: length}) | sort_by(-.count))
}')

jq -n \
  --arg since "$since" --arg until "$until_date" --arg login "$GH_LOGIN" \
  --argjson stats "$stats" \
  --argjson commits "$commits_by_repo" \
  --argjson authored "$prs_authored" \
  --argjson reviewed "$prs_reviewed" \
  --argjson errors "$errors" \
  '{
     window: {since: $since, until: $until},
     github_login: $login,
     stats: $stats,
     commits_by_repo: $commits,
     prs_authored: $authored,
     prs_reviewed: $reviewed,
     errors: $errors
   }'
