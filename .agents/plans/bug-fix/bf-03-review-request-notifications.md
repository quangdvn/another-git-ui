# BF-03: some review requests no longer notify

Found on 2026-12-02 during the roll-out 2 research. Status: open.

## Cause

- Since 2026-12-01, each github.com notification has a single reason, picked by priority: mention, team mention, assign, review requested, comment, manual, author, state change, subscribed ([changelog](https://github.blog/changelog/2026-11-24-more-predictable-notifications-on-github-com/)).
- `NotificationsPoller` keeps only `reason == "review_requested"`. So a review request on a PR where the user is also mentioned, team-mentioned or assigned no longer refreshes the inbox or posts a banner.
- The inbox itself is fine: it uses search.

## Steps

1. [ ] Candidates are new or updated pull-request threads whose reason is `review_requested`, `mention`, `team_mention` or `assign`.
2. [ ] Any candidate refreshes the inbox. A banner is posted only for candidates whose PR then shows under Review requested (same repository and number), so a plain mention doesn't pose as a review request.

→ verify: poller tests for each reason; an AppModel test where a mention-only PR gets no banner while a mention plus review request does.

## Done when

A review request that GitHub files under a higher-priority reason still refreshes the inbox and, when notifications are on, posts one banner.
