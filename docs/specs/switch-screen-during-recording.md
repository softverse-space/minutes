# Specification: switch the screen during a recording

- **Status:** Implemented (2026-12-03). Tested 2026-12-04: three switches between the built-in display and a Sidecar display. The disconnect (F3) is not tested yet
- **Date:** 2026-12-03
- **Decision:** [ADR-0040](../adr/0040-switch-screen-during-recording.md)
- **Amends:** [ADR-0003](../adr/0003-screencapturekit-recording.md) (one display for the whole recording)

## 1. Problem

The user selects the screen on the New session tab before the start. During the recording, the app shows the screen name, but the user cannot change it.

Example: the user records a meeting on the built-in display. Then the user connects an external monitor and moves the meeting window to it. The recording continues to show the built-in display. The shared content is lost from the video.

Today the only workaround is Stop and Continue (ADR-0029). This makes a new part and a short gap in the audio.

## 2. Goals and non-goals

**Goals**
1. The user selects another screen while the recording runs.
2. The audio (system audio and microphone) continues without a gap.
3. The session keeps one video file per part. Export (ADR-0038), recovery (ADR-0030), parts and merge (ADR-0029) and the frame tool need no change.
4. The list of screens updates when the user connects or disconnects a monitor during the recording.
5. A failed switch never stops the recording. The recording continues on the old screen.

**Non-goals (this version)**
- Record two screens at the same time.
- Record one window or one app in place of a screen.
- Switch from audio only to a screen, or from a screen to audio only, during the recording.
- Switch the microphone during the recording.
- Change the output resolution of the video during the recording.

## 3. Current state

| Area | Today |
|---|---|
| `ScreenRecorder.start` | Finds the `SCDisplay`, makes one `SCContentFilter` and one `SCStreamConfiguration`. Width and height come from this display and `videoMaxWidth` |
| `AVAssetWriter` | Fixed width and height from the start. The writer cannot change them later |
| `AppModel.refreshSources` | Returns early when `phase != .idle`. The list of screens does not update during a recording |
| `RecordingView` | Shows the name of `selectedDisplay`. No control |
| `IdleView` | Screen tiles with thumbnails. Sets `selectedDisplayID` |
| `session.json` | `displayName` of the session or of each part, set at the start |
| Recorded screen disconnected | ScreenCaptureKit stops the stream with an error (to verify in the spike). The app ends the recording with an error |

## 4. Options

| # | Option | Audio gap | Files | Work | Risk |
|---|---|---|---|---|---|
| A | **Change the filter of the running stream** (`SCStream.updateContentFilter`, `updateConfiguration`). The output size stays the same | No | One `.mov` | Small | A display with another aspect ratio gets black bars. To verify: a short glitch in the audio at the switch |
| B | Stop and start the stream, continue the same writer | Short gap | One `.mov` | Medium | Audio timestamps jump. Offsets and sync become complex |
| C | Automatic new part on switch (Stop and Continue in one click) | Short gap | New part | Small | More parts. The user sees "Part 2" for a simple switch |

**Proposal:** option A.

## 5. User flows

### F1 – Switch the screen

1. The recording runs. The popover shows the **Recording** view.
2. The Recording view has the section **Screen** with a tile for each screen: preview, name and resolution. The recorded screen has a red border and a record badge.
3. The app draws nothing on the screens. A first version drew a red frame around the recorded screen. The user rejected it (2026-12-04).
4. The user clicks another tile.
5. The recording continues on the new screen within about one second. The red border moves to the tile of the new screen.
6. The app saves the new screen as `selectedDisplayID`. The next session starts on it.

### F2 – Connect a monitor during the recording

1. The user connects a monitor.
2. The app gets `NSApplication.didChangeScreenParametersNotification`.
3. The app loads the list of screens again, without thumbnails.
4. The tiles from F1 show the new monitor. The app does not switch automatically.

### F3 – The recorded screen disconnects

1. The user disconnects the monitor that the app records.
2. The app switches to the main display (`CGMainDisplayID`) automatically, if the stream still runs.
3. The app shows a short message in the Recording view: "The screen disconnected. The recording continues on Built-in display."
4. If ScreenCaptureKit already stopped the stream, the app behaves as today: it ends the recording with an error and keeps the audio. See Q2.

### F4 – The switch fails

1. ScreenCaptureKit returns an error for `updateContentFilter`.
2. The stream keeps the old filter. The recording continues on the old screen.
3. The app shows: "Cannot switch to Display 2: <reason>. The recording continues on Built-in display."

## 6. Video output

1. The writer keeps the width and height from the start of the part.
2. The new configuration has the same `width` and `height`.
3. At the first switch, set `preservesAspectRatio = true` (macOS 14+) and `backgroundColor` black. A screen with another aspect ratio then gets black bars. The picture is not stretched.
4. At the first switch, set `scalesToFit = true`, so a larger screen fits in the frame.
5. The start of a recording does not change. The first screen is recorded with the same settings as before.
6. The frame rate, the pixel format, the cursor and the audio settings stay the same.

Consequence: when the first screen is small (for example a 1440 px wide built-in display) and the second is a large 4K monitor, the second screen is scaled down to the first size. Text can be smaller. See Q1.

## 7. Changes in the app

| Area | Change |
|---|---|
| `ScreenRecorder` | New `func switchDisplay(to displayID: CGDirectDisplayID) async throws`. It finds the `SCDisplay`, makes a new filter and calls `updateConfiguration` and `updateContentFilter` on the running stream. It keeps the current `SCStreamConfiguration` (stored at the start). It throws `RecorderError.displayNotFound` when the display is gone. No change in the writers or the timeline |
| `ScreenRecorder.start` | Store the `SCStreamConfiguration`. No other change: the aspect settings come only at the first switch, so a recording without a switch stays the same as before |
| `AppModel` | New `func switchRecordingDisplay(to id: CGDirectDisplayID) async`. Only in `phase == .recording` and only when `recordingCapturesScreen`. On success: set `selectedDisplayID`, update the screen name in `session.json` (section 8). On failure: set `errorMessage`, keep the old screen |
| `AppModel` | New `recordingDisplayID` and `recordingDisplayName`: the screen that the recorder records now. `RecordingView` shows it in place of `selectedDisplay`. Messages use the existing `errorMessage` banner of the popover |
| `AppModel` | Observe `NSApplication.didChangeScreenParametersNotification`. During a recording, load the screens without thumbnails (`SourceCatalog.displays(withThumbnails: false)`). If the recorded screen is gone, run F3 |
| `AppModel.refreshSources` | No change for the idle state. A new small function refreshes only `displays` during a recording |
| `RecordingView` | Section **Screen** with `DisplayTile`s. The recorded tile is red. Disabled in `phase == .stopping` and while a switch runs |
| String Catalog | New texts in English and Slovak (section 9) |

The tiles keep the previews from the New session tab. When a monitor connects, the app makes a preview of the new screen.

First test (2026-12-03): setting `SCStreamConfiguration.backgroundColor` crashed the app in `updateConfiguration`. The property does not retain the color. The app does not set it now. The default background is black.

## 8. Data in `session.json`

1. `displayName` of the session or of the part keeps the screen of the start.
2. New optional field `screenSwitches` on the session and on each part: a list of `{ "at": <seconds from the start of the part>, "displayName": "<name>" }`.
3. Old app versions ignore the unknown field. `SessionMetadata` decodes it as optional.
4. The summary and the export do not use the field in this version. It helps to explain a change in the video later.

See Q3.

## 9. UI texts

| English | Slovak |
|---|---|
| Switch screen | Prepnúť obrazovku |
| The recording continues on %@. | Nahrávanie pokračuje na %@. |
| Cannot switch to %1$@: %2$@. The recording continues on %3$@. | Nedá sa prepnúť na %1$@: %2$@. Nahrávanie pokračuje na %3$@. |
| The screen disconnected. The recording continues on %@. | Obrazovka sa odpojila. Nahrávanie pokračuje na %@. |
| The screen disconnected. Cannot switch to %1$@: %2$@. | Obrazovka sa odpojila. Nedá sa prepnúť na %1$@: %2$@. |

## 10. Risks

| Risk | Mitigation |
|---|---|
| A short gap or glitch in system audio at the switch | Spike: record a test tone and switch 10 times. Check the `.m4a` for gaps |
| `updateContentFilter` behaves differently on macOS 15 and 26 | Spike on both versions. The app needs macOS 15+ |
| Frames with another status (`.idle`, `.blank`) right after the switch | `handleVideo` already skips incomplete frames. The video holds the last frame |
| The disconnected screen stops the stream before the app can switch | F3 step 4: the current error handling stays. Q2 |
| The 4K screen is too small in the video | Q1 |
| A change that breaks a running recording | Test with long recordings (1+ h) and 2+ switches before a release. Never install a new build while a recording runs |

## 11. Plan

1. Accept ADR-0040.
2. Spike: a test build with a different bundle ID is not allowed (see the memory about the Screen Recording permission). Use the normal debug build, not during a real recording. Check:
   - audio continuity at the switch,
   - the aspect ratio with black bars,
   - what happens when the recorded monitor disconnects (does the stream stop or not).
3. `ScreenRecorder.switchDisplay` and the stored configuration.
4. `AppModel`: switch, screen notification, F3, `screenSwitches`.
5. `RecordingView`: the screen menu. UI texts EN and SK.
6. Manual test plan (section 12).
7. Update `CHANGELOG.md`, the user guide (`apps/site/index.html`, EN and SK), `README.md`, the wiki pages `ui` and `architecture`.

## 12. Manual test plan

1. Record 2 minutes. Switch from the built-in display to an external monitor and back. Check the video, the export and the summary frames.
2. Connect a monitor during the recording. Check that the menu shows it.
3. Disconnect the recorded monitor during the recording. Check F3.
4. Switch between screens with different aspect ratios (16:10 and 16:9 or ultrawide). Check the black bars.
5. Audio only (ADR-0032): the menu does not appear.
6. Continue a session (ADR-0029) after a switch. The new part starts on the last screen.
7. Crash the app after a switch (kill the process). Check recovery (ADR-0030).
8. Long recording: 1 h with 3 switches. Check the audio offset at the end.

## 13. Open questions

- **Q1:** The output size comes from the first screen. Should the app use a fixed size for every recording (for example `videoMaxWidth` × 16:9 or the largest connected screen), so a later larger screen keeps its detail? **Proposal:** keep the first screen size in this version. Measure the text readability in the spike.
- **Q2:** If ScreenCaptureKit stops the stream when the recorded screen disconnects, should the app start a new part on the main display automatically? **Proposal:** decide after the spike. The first version keeps the current error handling.
- **Q3:** Is `screenSwitches` in `session.json` useful, or is it unnecessary data? **Proposal:** add it. It is small and it explains a jump in the video.
- **Q4:** Should the menu of the menu bar icon (ADR-0033) also offer **Switch screen**? **Proposal:** no. The popover is enough.
