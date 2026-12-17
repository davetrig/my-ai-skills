## Git

Do not run `git commit` or `git push` unless explicitly asked. Leave committing and pushing to the user.

## Pull Requests

Do not mention any Jira ticket other than the specific one related to the PR, in the PR title, description, comments or commit messages. That covers URLs and bare keys (for example `FAX-1234`) alike. Linking other Jira tickets causes them to get auto-moved to the `Deployed` state when the app is deployed. Describe related work in words instead (for example "the follow-up webhook story").

## Posting on my behalf

When posting or replying on my behalf (PR comments and review replies only, not Jira or Slack), start the message with 🤖 and the AI model used in brackets. Example:

🤖 [Opus 5.5] I reviewed and blah blah blah...
