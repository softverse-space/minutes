# ADR-0040: Switch the screen during a recording

- **Status:** Proposed
- **Date:** 2026-12-03
- **Decided by:** Henrich Neuschl

## Context

The recorder captures one display for the whole recording ([ADR-0003](0003-screencapturekit-recording.md)). The user selects it before the start. When the user connects a monitor during a meeting and moves the shared content to it, the video does not show the content. The only workaround is Stop and Continue ([ADR-0029](0029-session-parts-continue-and-merge.md)), which makes a new part and a gap in the audio.

The `AVAssetWriter` has a fixed output size from the start. ScreenCaptureKit can change the filter and the configuration of a running stream.

Specification: [switch-screen-during-recording](../specs/switch-screen-during-recording.md).

## Options

1. **Change the filter of the running stream** (`SCStream.updateContentFilter`, `updateConfiguration`) – no audio gap, one video file, small change. A screen with another aspect ratio gets black bars. A larger screen is scaled down to the first size.
2. **Stop and start the stream, keep the writer** – one video file, but a short audio gap and complex timestamps.
3. **Automatic new part on switch** – simple, reuses ADR-0029. But a gap in the audio and more parts for a simple action.

## Decision

Option 1.

- The Recording view shows all screens as tiles with a preview. The recorded screen has a red tile. A click on another tile switches to it.
- The app draws nothing on the screens. Only the tile in the popover marks the recorded screen.
- The output size of the video stays the same. At the first switch, the recorder sets `preservesAspectRatio` and `scalesToFit`. The default background is black.
- During a recording, the app loads the list of screens again when the screen configuration changes.
- If the recorded screen disconnects and the stream still runs, the app switches to the main display.
- A failed switch keeps the old screen. It never stops the recording.
- `session.json` gets the optional field `screenSwitches`.

## Consequences

- The user can follow the shared content across monitors without a new part.
- Export, recovery, parts, merge and the frame tool need no change: the part still has one video file with one timeline.
- A later screen with a higher resolution loses detail in the video (open question Q1 in the specification).
- The behavior when the recorded screen disconnects depends on ScreenCaptureKit. A spike must verify it.
- Verify: audio continuity at the switch, black bars, disconnect of the recorded monitor, a long recording with several switches, recovery after a crash.
