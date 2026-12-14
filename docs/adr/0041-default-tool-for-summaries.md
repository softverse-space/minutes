# ADR-0041: Default tool for summaries

- **Status:** Proposed
- **Date:** 2026-12-14
- **Decided by:** Henrich Neuschl

## Context

A new summary starts with OpenCode and its default model. When OpenCode is off, it starts with the first tool that is on ([ADR-0017](0017-model-choice-and-claude.md)). A user who turns on OpenCode and Claude, but uses Claude most of the time, must change the model in each Summary card.

Each tool already has a default model in the Models tab.

## Options

1. **A default tool in Settings → Summary → Defaults** – the list shows only the tools that are on. The model stays the default model of the tool in the Models tab. One place for each value.
2. **A default tool and model in one picker** – the same picker as in the Summary card. But the default model of a tool is then in two places.
3. **Remember the last choice** – no new setting. But a cloud model can carry over to a sensitive meeting by mistake.

## Decision

Option 1.

- The setting `defaultSummaryEngine` stores the tool. An empty value means the first tool that is on.
- When the stored tool is off, a new summary starts with the first tool that is on. The setting stays, and it applies again when the user turns the tool on.
- Each session still starts with the default, as before. The app does not remember the last choice.

## Consequences

- The Defaults section of the Summary tab has a new row Tool. Each option shows the default model of the tool.
- The logic is in `SummaryModelChoice.defaultChoice` in OMSCore and has unit tests.
- The model lists still load when the popover opens and when a tool is turned on in Settings. The app does not check them on a timer.
