# ADR-0038: Video export of a session

- **Status:** Proposed
- **Date:** 2026-12-02
- **Decided by:** Henrich Neuschl

## Context

After a meeting, the user wants to share the meeting as one video file: the screen, the microphone and the system audio together. Often the user wants only a part of it, for example from minute 25 to the end.

The session already has all the data for a correct sync:

- `recording.mov` starts at the first video frame. This is time 0 of the recording.
- Each audio track (`audio/mic.m4a`, `audio/system.m4a`) has an `offset` in `session.json`: the time between the first video frame and its first audio sample.
- `AudioTrackWriter` fills gaps with silence and writes zeros for mute. So the time in an audio file is the real time.
- The video and the audio have time stamps from the same ScreenCaptureKit clock.
- A session with parts has one combined timeline. The transcript uses it ([ADR-0029](0029-session-parts-continue-and-merge.md)).

The audio tracks are separate files. A normal player plays only one audio track of a file.

## Options

1. **ffmpeg** (`-itsoffset`, `amix`, `-ss`, `-to`).
   - Advantages: one command. The app uses ffmpeg already for frames.
   - Disadvantages: ffmpeg is optional. No preview in the app. The app must parse the progress.
2. **AVFoundation: `AVMutableComposition` + `AVAudioMix` + `AVAssetExportSession`.**
   - Advantages: no external tool. The preview in `AVPlayer` uses the same composition as the export: what the user hears is what the file gets. Hardware encoders. Progress and cancel are built in.
   - Disadvantages: AVFoundation does not read `mkv` and some other formats of imported videos.

## Decision

We select option 2.

**Timeline**
- The export uses the combined timeline of the session, the same as the transcript. A time in the transcript is the same time in the export window.
- A range on this timeline becomes one segment per part. The breaks between the parts are not in the output.
- `VideoExport` in OMSCore computes the segments, the place of each audio track and the map between the timeline and the output. It has no AVFoundation code, so it has tests.

**Composition**
- One video track. Each part adds its video piece one after another.
- One composition track per speaker (microphone, system audio). The audio piece of a part goes to `offset` seconds after its video piece.
- `AVAudioMix` sets the volume of each track. The export mixes all audio tracks into one track.
- The app keeps a reference to each `AVURLAsset`. An `AVAssetTrack` does not keep its asset, and without the asset the track does not load.

**Export**
- Video: MPEG-4. Default: Full HD, H.264 (`AVAssetExportPreset1920x1080`), plays everywhere. Option: the recorded size, HEVC.
- A range without video (an audio-only session) gives an M4A file.
- The export re-encodes the video. So the cut is exact to the frame, not to the nearest key frame.
- The export writes a hidden temporary file first. Only a complete export gets the chosen name.
- **Crop:** the user can keep only a part of the screen. `VideoCrop` (OMSCore) keeps the crop as fractions of the picture (0…1, origin top left). An `AVVideoComposition` scales each part to the size of the first part and moves the crop to the origin. The render size is the crop in pixels, with even width and height. The quality preset then scales the result down to Full HD when it is larger.
- The export holds the session with the operation `export` ([ADR-0023](0023-ai-tool-boundaries-and-job-safety.md)). A cleanup cannot delete the files during the export.

**UI**
- Session detail: a **Screen recording** card with **Export video…**, and the same item in **More actions**. Both open a window for that session.
- The player is the AppKit `AVPlayerView`. SwiftUI `VideoPlayer` crashed the app when its type loaded (`_AVKit_SwiftUI`).
- The window uses the card style of the popover: the preview on top, then the cards **Range**, **Picture** and **Sound**, the transcript in a sidebar on the right, and a bar at the bottom with the length, the size, the format and the export button.
- The window has a player, a range bar with the breaks between the parts, start and end fields (`25:00`, `1:05:30`), buttons that take the playhead, and the transcript. A click on a transcript segment plays from it. **Start here** and **End here** set the range.
- Switches and volume for the microphone and the system audio. The preview changes at once.
- **Crop:** a frame over the preview. The area outside is dark. A drag moves the frame, a drag of a corner changes its size. **Whole screen** resets it. The preview itself is not cropped, so the user always sees what is outside the frame.
- The progress in percent and **Cancel**. After the export: **Show in Finder**.

## Consequences

- No new dependency.
- Re-encoding takes time. On Apple silicon the hardware encoder makes a 1-hour export in a few minutes. To verify with a real recording.
- Parts with different screen sizes go into one video track. To verify how the export shows a part with another size.
- Drift between the tracks in long recordings is an open question ([open-questions](../../wiki/pages/open-questions.md)). The export shows it, if it exists. A test with a synthetic file (flash and beeps, audio offset 0.25 s) gave the sound and the picture at the same time within 1 ms.
- An imported video that AVFoundation cannot read (for example `mkv`) gives an audio-only export.
