#!/usr/bin/env bash
# GitHub helpers for the davetrig-copilot-review-loop skill. Needs gh and jq.
#
#   copilot_review.sh request [PR]                    request (or re-request) a Copilot review; prints the UTC request time
#   copilot_review.sh wait [PR] SINCE [TIMEOUT_SECS]  block until Copilot submits a review after SINCE; prints it as JSON
#   copilot_review.sh threads [PR]                    unresolved review threads as a JSON array
#   copilot_review.sh reply [PR] COMMENT_ID BODY_FILE reply to a review comment with the contents of BODY_FILE
#   copilot_review.sh resolve THREAD_ID               resolve a review thread
#
# PR defaults to the current branch's PR. `wait` exits 2 on timeout.
set -euo pipefail

BOT_REVIEW_LOGIN="copilot-pull-request-reviewer[bot]"
POLL_SECS=30

repo() { gh repo view --json nameWithOwner --jq .nameWithOwner; }

pr_number() {
  if [[ -n "${1:-}" ]]; then echo "$1"; else gh pr view --json number --jq .number; fi
}

# Copilot's review summary opens with a verdict heading; "No actionable issues" is its clean-bill wording.
verdict_of() {
  case "$1" in
    *"🟢"*) echo green ;;
    *"🔵"*) echo blue ;;
    *"🟡"*) echo yellow ;;
    *"No actionable issues"*) echo green ;;
    *) echo unknown ;;
  esac
}

latest_review_since() {
  local pr="$1" since="$2"
  gh api --paginate "repos/$(repo)/pulls/$pr/reviews" |
    jq -s --arg login "$BOT_REVIEW_LOGIN" --arg since "$since" \
      '[.[][] | select(.user.login == $login and .submitted_at > $since)] | last // empty'
}

cmd_request() {
  local pr since
  pr="$(pr_number "${1:-}")"
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  gh pr edit "$pr" --add-reviewer "@copilot" > /dev/null
  echo "$since"
}

cmd_wait() {
  local pr since timeout=900 deadline review body
  # The PR number is optional, so tell the arguments apart by the ISO timestamp.
  if [[ "$1" =~ ^[0-9]{4}- ]]; then pr="$(pr_number)"; since="$1"; timeout="${2:-900}"
  else pr="$(pr_number "$1")"; since="$2"; timeout="${3:-900}"; fi
  deadline=$((SECONDS + timeout))

  while true; do
    review="$(latest_review_since "$pr" "$since")"
    if [[ -n "$review" ]]; then
      body="$(jq -r .body <<< "$review")"
      jq --arg verdict "$(verdict_of "$body")" \
        '{id, state, submitted_at, commit_id, verdict: $verdict, body}' <<< "$review"
      return 0
    fi
    if (( SECONDS >= deadline )); then
      echo "Timed out after ${timeout}s waiting for a Copilot review of PR $pr" >&2
      return 2
    fi
    sleep "$POLL_SECS"
  done
}

cmd_threads() {
  local pr owner name
  pr="$(pr_number "${1:-}")"
  owner="$(repo | cut -d/ -f1)"
  name="$(repo | cut -d/ -f2)"
  gh api graphql -F owner="$owner" -F name="$name" -F pr="$pr" -f query='
    query($owner: String!, $name: String!, $pr: Int!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $pr) {
          reviewThreads(first: 100) {
            nodes {
              id isResolved isOutdated
              comments(first: 1) { nodes { databaseId author { login } path line originalLine body } }
            }
          }
        }
      }
    }' |
    jq '[.data.repository.pullRequest.reviewThreads.nodes[]
         | select(.isResolved == false)
         | .comments.nodes[0] as $c
         | {thread_id: .id, comment_id: $c.databaseId, author: $c.author.login, outdated: .isOutdated,
            path: $c.path, line: ($c.line // $c.originalLine), body: $c.body}]'
}

cmd_reply() {
  local pr comment_id body_file
  if [[ $# -ge 3 ]]; then pr="$(pr_number "$1")"; comment_id="$2"; body_file="$3"
  else pr="$(pr_number)"; comment_id="$1"; body_file="$2"; fi
  gh api -X POST "repos/$(repo)/pulls/$pr/comments/$comment_id/replies" -F "body=@$body_file" --jq .html_url
}

cmd_resolve() {
  gh api graphql -f query='mutation($id: ID!) { resolveReviewThread(input: {threadId: $id}) { thread { isResolved } } }' \
    -f id="$1" --jq .data.resolveReviewThread.thread.isResolved
}

case "${1:-}" in
  request) shift; cmd_request "$@" ;;
  wait) shift; cmd_wait "$@" ;;
  threads) shift; cmd_threads "$@" ;;
  reply) shift; cmd_reply "$@" ;;
  resolve) shift; cmd_resolve "$@" ;;
  *) sed -n '2,11p' "$0" >&2; exit 1 ;;
esac
