---
name: davetrig-copilot-review-loop
description: >-
  Run the Copilot review cycle on the user's own draft PR until Copilot has nothing left to address: request a Copilot review, wait for it, evaluate and fix its comments, commit, push, reply, resolve, and re-request. Use when the user asks to run, start, or loop the Copilot review, get Copilot to review the PR until it's clean, or "do the Copilot loop". Given a PR number, runs in its own worktree in the background so the user can keep working elsewhere. Not for human reviewers or someone else's PR.
---

# Davetrig Copilot Review Loop

Automates the stage-2/3 Copilot cycle on the user's own draft PR. Invoking this skill is the user's explicit request to commit, push, reply to Copilot's threads, and resolve them on this PR's branch. It authorizes nothing beyond that.

## Modes

- **Current branch (no argument):** works in the checked-out branch's PR, interactive. Decisions are asked as they come up (step 9).
- **Background (a PR number argument):** works on that PR in a separate worktree and dox-compose workspace, never touching the user's checkout. Meant to be run by a background agent. It can't ask questions, so decisions are deferred and returned in the final report. See "Background mode" below; everything else applies to both modes.

## Preconditions

- Read `/Users/davetrig/my-ai-skills/docs/GIT.md` and `CODING.md` first.
- `gh auth status` passes. Work from the PR's checked-out branch with a clean working tree; if there are uncommitted changes, ask before touching them.
- Sync with the remote before anything else: `git fetch`, then `git pull --rebase` (never a merge commit, never force). CI pushes to PR branches (automated master merges, GraphQL schema commits), so the local branch is often behind. If the rebase conflicts, stop and report. Confirm `git status -sb` shows no ahead/behind.
- The PR is a draft (`gh pr view N --json isDraft`). If it isn't, stop and tell the user; don't offer to continue. Once a PR is ready for review Copilot re-reviews every commit on its own, so the loop's requests and pushes would collide with those automatic reviews and notify human reviewers.
- In background mode these apply to the worktree, and wherever this says "ask" (uncommitted changes), stop and report instead, since there is nobody to ask.
- Find the PR's own Jira key (branch name or title). It is the only ticket that may appear in commit messages and replies.

All GitHub calls go through `scripts/copilot_review.sh` (next to this file; subcommands: `request`, `wait`, `threads`, `reply`, `resolve`). It defaults to the current branch's PR.

## Background mode

Setup, before the loop:

1. **Validate the PR.** `gh pr view N --json state,isDraft,headRefName,isCrossRepository,url`. It must be open, a draft, and not from a fork; otherwise stop and report.
2. **Worktree.** Reuse an existing worktree for the head branch if `git worktree list` shows one. Otherwise `git fetch origin BRANCH` and `git worktree add /Users/davetrig/work/.pr-worktrees/<repo>-pr-N BRANCH` (create the local branch tracking `origin/BRANCH` if there isn't one). If git refuses because the branch is checked out somewhere else, such as the user's main checkout, don't switch or detach it; stop and tell the user to move off the branch. Run every later command from the worktree directory.
3. **Workspace (specs and rubocop need the container).** Follow the repo's workspace workflow: `dox-workspace ls`, then `dox-workspace create pr-N <app service>` if none matches, `dox-workspace project add pr-N <service> <absolute worktree path>`, and start the services with `dox-dc [--auth-lite] [--kafkaless] up -d <service> --workspace pr-N` using the lightest modes the specs allow. Verify with `dox-do -T -s <service> --workspace pr-N -- git rev-parse HEAD` that the container sees the worktree. From then on, every `dox-do`/`dox-dc` call passes `--workspace pr-N`; a bare call would hit the user's base stack. Use only the workspace you created or that is mapped to this worktree; never stop, remap, or destroy any other. If startup reports `AWS_LOGIN_REQUIRED`, stop and tell the user to log in and re-run.
4. **Pass the PR number** to every `copilot_review.sh` call.

During the loop:

- No `AskUserQuestion`. Treat step 9 as "defer": leave each needs-a-decision thread open with no reply, and record it for the final report with its location, a one-line summary, and your recommendation with a reason. Keep going with the rest of the round and re-request as usual.
- Spec runs regenerate `db/schema.rb` and `db/colleagues_schema.rb`. Before committing or pulling, restore them with `git checkout --` unless the PR itself changes them (`git diff origin/master...HEAD --name-only`).

Cleanup, always, even after a failure: if the worktree is clean and in sync with the remote, run `dox-workspace down pr-N` and `git worktree remove <path>`. If there are uncommitted or unpushed changes, leave both in place and report the path. Never run `dox-workspace cleanup`.

The final report must stand alone, since the user wasn't watching: PR URL, rounds, final verdict, what was fixed and declined, the deferred decisions with recommendations, remaining human threads, CI status of the latest commit if known, and the cleanup state.

## The loop

Maximum **5 rounds**. Each round:

1. **Draft check.** Re-check `isDraft` at the start of every round and again just before pushing in step 7. If the PR has become ready for review, stop before pushing or requesting anything, and report what is still unpushed.
   **Request.** Only when `git status -sb` shows the local branch matches its upstream, so Copilot reviews the pushed code. `copilot_review.sh request` prints the UTC request time; keep it as `SINCE`.
2. **Wait.** Run `copilot_review.sh wait SINCE 900` with `run_in_background`; it exits when Copilot submits a review after `SINCE` (exit 2 on timeout). Don't poll its output or sleep in the foreground. On timeout, tell the user and stop. It prints the review as JSON with a `verdict`:
   - `green` (🟢 Approval recommended, or "No actionable issues")
   - `blue` (🔵 Needs a closer look)
   - `yellow` (🟡 Changes recommended)
   - `unknown`: read the body and judge.

   Check the review's `commit_id`. If it predates your last push (the review ran on old code), discard it and re-request. Automated commits that landed after the review started are fine.
3. **Sync and collect.** First `git fetch` and `git pull --rebase`, so you evaluate the code as it is now, including any automated commits. Then `copilot_review.sh threads` lists unresolved threads. Keep the ones authored by `copilot-pull-request-reviewer`; leave human threads alone (report them at the end). The review body can also list findings that aren't inline threads; read it.
4. **Stop check.** Stop the loop successfully when the verdict is `green`, or `blue` with no unresolved Copilot threads (other than ones the user deferred) and nothing actionable in the body. Otherwise continue.
5. **Evaluate adversarially, one comment at a time.** Read the code the comment points at and verify the claim (reproduce it when practical, e.g. in the container or against library source) before deciding:
   - **Valid:** fix it. Add or extend a regression spec; confirm it fails without the fix and passes with it when practical.
   - **Invalid, already handled, or a deliberate decision of the user's:** don't change code; reply with the reasoning, citing the code or earlier decision.
   - **Needs a decision** (product behavior, auth/PII scope, a trade-off the user hasn't weighed in on, a large or risky refactor, or it contradicts a decision recorded in memory or the PR): don't act on it yet and don't reply. Finish the rest of the round, then ask (step 9).
6. **Verify.** Run the affected specs with `dox-do bin/rspec ...` and `dox-do bundle exec rubocop <changed files>`. Don't run the whole suite. Fix anything you broke before committing.
7. **Commit and push.** One commit per round, a descriptive message in the repo's style, no Jira key other than the PR's own. Before pushing, re-check that the PR is still a draft (step 1), then `git fetch` and `git pull --rebase` to pick up anything CI added since step 3; re-run the affected specs if the rebase brought in changes to files you touched. Then a plain `git push`. If it is rejected, pull --rebase and push once more; if it still fails, stop and report. Never force-push, amend pushed commits, or skip hooks. Run the push as its own command and read the result; don't chain later steps onto it.
8. **Reply and resolve.** Only after the push succeeded and `git status -sb` shows the branch in sync, because the replies say the fix is in. For every thread you handled, write the reply to a temp file in the scratchpad directory and run `copilot_review.sh reply COMMENT_ID FILE`, then `copilot_review.sh resolve THREAD_ID`. Start each reply with `🤖 [<model name>]` (for example `🤖 [Opus 5.5]`), per `GIT.md`. Replies state what changed (or why nothing did) in two or three sentences, with no PHI, no other ticket keys, and no apology or filler. Threads waiting on a decision get no reply and stay open.
9. **Ask about decisions** (current-branch mode; in background mode defer as described above). If the round has any needs-a-decision threads, call `AskUserQuestion` before re-requesting Copilot, once per round with all of them (a question per thread, up to 4). Name the thread (`path:line`), summarize the comment in a sentence, say what you recommend and why, and offer: the recommended action, an alternative if there is a real one, and "Defer: leave it open and continue". The user can also answer "Other" with their own decision or "stop".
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
