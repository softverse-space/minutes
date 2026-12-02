# ADR-0039: Order of the cards in the session detail

- **Status:** Proposed
- **Date:** 2026-12-02
- **Decided by:** Henrich Neuschl
- **Amends:** [ADR-0036](0036-session-detail-result-first-and-shared-styles.md) (the order of the cards only)

## Context

[ADR-0036](0036-session-detail-result-first-and-shared-styles.md) put the Outputs card first. The video export ([ADR-0038](0038-video-export-of-a-session.md)) added a fourth card for the recording. The user found the order not logical: the transcript is the base of the summaries, but it was below them.

## Options

1. **Keep the result first** (Outputs, Recording, Transcript, Summary) – the summaries are at the top, but the cards do not follow the work.
2. **Follow the work** (Transcript, Outputs, Summary, Recording) – the transcript comes first, then the summaries made from it, then the form for a new summary. The export of the recording is an extra task, so it is at the end.

## Decision

We select option 2.

- The order is: **Transcript**, **Outputs** (when the session has summaries), **Summary**, **Screen recording** (or **Audio recording**).
- The other rules of ADR-0036 stay: the Summary card is a closed row when a summary exists, and a new summary closes the form.

## Consequences

- The summaries are still visible without a scroll in most sessions: the Transcript card is one row.
- The Recording card is at the end, so a long open summary form can push it below the visible area. The **More actions** menu has the same item.
