---
name: davetrig-copilot-review-loop
description: >-
  Run the Copilot review cycle on the user's own draft PR until Copilot has nothing left to address: request a Copilot review, wait for it, evaluate and fix its comments, commit, push, reply, resolve, and re-request. Use when the user asks to run, start, or loop the Copilot review, get Copilot to review the PR until it's clean, or "do the Copilot loop". Not for human reviewers or someone else's PR.
---

# Davetrig Copilot Review Loop

Automates the stage-2/3 Copilot cycle on the user's own draft PR. Invoking this skill is the user's explicit request to commit, push, reply to Copilot's threads, and resolve them on this PR's branch. It authorizes nothing beyond that.

## Preconditions

- Read `/Users/davetrig/my-ai-skills/docs/GIT.md` and `CODING.md` first.
- `gh auth status` passes. Work from the PR's checked-out branch with a clean working tree; if there are uncommitted changes, ask before touching them.
- The PR is a draft. If it isn't, say so and ask before continuing: re-requesting a review on a ready PR is visible to human reviewers.
- Find the PR's own Jira key (branch name or title). It is the only ticket that may appear in commit messages and replies.

All GitHub calls go through `scripts/copilot_review.sh` (next to this file; subcommands: `request`, `wait`, `threads`, `reply`, `resolve`). It defaults to the current branch's PR.

## The loop

Maximum **5 rounds**. Each round:

1. **Request.** `copilot_review.sh request` prints the UTC request time; keep it as `SINCE`.
2. **Wait.** Run `copilot_review.sh wait SINCE 900` with `run_in_background`; it exits when Copilot submits a review after `SINCE` (exit 2 on timeout). Don't poll its output or sleep in the foreground. On timeout, tell the user and stop. It prints the review as JSON with a `verdict`:
   - `green` (🟢 Approval recommended, or "No actionable issues")
   - `blue` (🔵 Needs a closer look)
   - `yellow` (🟡 Changes recommended)
   - `unknown`: read the body and judge.
3. **Collect.** `copilot_review.sh threads` lists unresolved threads. Keep the ones authored by `copilot-pull-request-reviewer`; leave human threads alone (report them at the end). The review body can also list findings that aren't inline threads; read it.
4. **Stop check.** Stop the loop successfully when the verdict is `green`, or `blue` with no unresolved Copilot threads (other than ones the user deferred) and nothing actionable in the body. Otherwise continue.
5. **Evaluate adversarially, one comment at a time.** Read the code the comment points at and verify the claim (reproduce it when practical, e.g. in the container or against library source) before deciding:
   - **Valid:** fix it. Add or extend a regression spec; confirm it fails without the fix and passes with it when practical.
   - **Invalid, already handled, or a deliberate decision of the user's:** don't change code; reply with the reasoning, citing the code or earlier decision.
   - **Needs a decision** (product behavior, auth/PII scope, a trade-off the user hasn't weighed in on, a large or risky refactor, or it contradicts a decision recorded in memory or the PR): don't act on it yet and don't reply. Finish the rest of the round, then ask (step 9).
6. **Verify.** Run the affected specs with `dox-do bin/rspec ...` and `dox-do bundle exec rubocop <changed files>`. Don't run the whole suite. Fix anything you broke before committing.
7. **Commit and push.** One commit per round, a descriptive message in the repo's style, no Jira key other than the PR's own. Plain `git push`. Never force-push, amend pushed commits, or skip hooks.
8. **Reply and resolve.** For every thread you handled, write the reply to a temp file in the scratchpad directory and run `copilot_review.sh reply COMMENT_ID FILE`, then `copilot_review.sh resolve THREAD_ID`. Replies state what changed (or why nothing did) in two or three sentences, with no PHI, no other ticket keys, and no apology or filler. Threads waiting on a decision get no reply and stay open.
9. **Ask about decisions.** If the round has any needs-a-decision threads, call `AskUserQuestion` before re-requesting Copilot, once per round with all of them (a question per thread, up to 4). Name the thread (`path:line`), summarize the comment in a sentence, say what you recommend and why, and offer: the recommended action, an alternative if there is a real one, and "Defer: leave it open and continue". The user can also answer "Other" with their own decision or "stop".
   - A decision: carry it out as one more fix or reply (steps 5-8 for that thread: change, verify, commit, push, reply, resolve).
   - Defer: leave the thread open with no reply, and don't ask about it again in later rounds.
   - Stop: go straight to the final report.
10. If anything was pushed, start the next round at step 1. If nothing was pushed (every comment invalid or deferred), stop; re-requesting would just return the same review.

## Stop conditions

Stop and report when: the verdict is green or a clean blue; five rounds have run; a wait times out; the same finding comes back twice after a fix (Copilot and the fix disagree; hand it to the user); the user answers "stop" to a decision question; or only deferred threads remain.

## Guardrails

- Smallest safe change per comment. Don't refactor beyond what a valid comment needs, and flag any shared-library change.
- Don't mention any Jira ticket other than the PR's own in commits or replies; describe related work in words.
- Never include PHI/PII or secrets in commits, replies, or logs.
- Don't post PR comments other than replies to Copilot's threads, and don't edit the PR title or body unless a fix makes the description wrong (then tell the user what you changed).
- Don't merge, mark ready for review, or request human reviewers.
- If CI is red on the latest commit at the end, report it; don't wait for CI between rounds.

## Final report

Concise: rounds run, final verdict, per-round list of comments (fixed / declined with reason / left open for a decision), commits pushed, remaining unresolved threads (including human ones), and CI status of the latest commit if known.
