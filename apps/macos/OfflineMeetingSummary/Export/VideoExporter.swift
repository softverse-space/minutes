import AVFoundation
import OMSCore

enum VideoExportError: LocalizedError {
    case noMedia
    case emptyRange
    case unreadable(String)
    case exportUnavailable
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noMedia: String(localized: "The session has no video or audio to export.")
        case .emptyRange: String(localized: "The selected range has no recording.")
        case .unreadable(let name): String(localized: "The app cannot read \(name).")
        case .exportUnavailable: String(localized: "The video export is not available for this recording.")
        case .failed(let message): String(localized: "The export failed: \(message)")
        }
    }
}

/// Size and codec of the exported video.
enum VideoExportQuality: String, CaseIterable, Identifiable {
    /// H.264, at most 1920 × 1080. Plays everywhere.
    case fullHD
    /// HEVC in the recorded size.
    case original

    var id: String { rawValue }

    var preset: String {
        switch self {
        case .fullHD: AVAssetExportPreset1920x1080
        case .original: AVAssetExportPresetHEVCHighestQuality
        }
    }
}

/// What goes into the exported file.
struct VideoExportOptions: Equatable {
    var includeMicrophone = true
    var includeSystem = true
    var microphoneVolume: Float = 1
    var systemVolume: Float = 1
    var quality: VideoExportQuality = .fullHD

    func includes(_ speaker: Speaker) -> Bool {
        speaker == .me ? includeMicrophone : includeSystem
    }

    func volume(_ speaker: Speaker) -> Float {
        speaker == .me ? microphoneVolume : systemVolume
    }
}

/// One recording with its loaded tracks.
struct LoadedExportSource {
    struct Audio {
        /// A track does not keep its asset. Without this reference the track stops to work.
        let asset: AVURLAsset
        let track: AVAssetTrack
        let source: VideoExport.AudioSource
        let duration: Double
    }

    /// The duration is the length of the media files.
    var source: VideoExport.Source
    let videoAsset: AVURLAsset?
    let video: AVAssetTrack?
    let videoDuration: Double
    /// Size of the picture as it shows, after the rotation of the track.
    let videoSize: CGSize
    let videoTransform: CGAffineTransform
    let frameRate: Float
    let audio: [Audio]
}

/// Builds one AVFoundation composition from the recordings of a session and exports it (ADR-0038).
///
/// All tracks of one recording have times from the same clock. The video starts at 0. Each audio track starts
/// at its `offset`. So the composition places each audio track at its offset and the sound stays in sync with the picture.
@MainActor
enum VideoExporter {
    /// The time scale of the composition: one audio sample at 48 kHz.
    private static let timescale: CMTimeScale = 48_000

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: timescale)
    }

    /// Loads the tracks of each recording and sets its duration from the files.
    static func load(_ sources: [VideoExport.Source]) async throws -> [LoadedExportSource] {
        var result: [LoadedExportSource] = []
        for source in sources {
            var videoAsset: AVURLAsset?
            var videoTrack: AVAssetTrack?
            var videoDuration = 0.0
            var videoSize = CGSize.zero
            var videoTransform = CGAffineTransform.identity
            var frameRate: Float = 30
            if let url = source.video {
                let asset = AVURLAsset(url: url)
                videoAsset = asset
                // An imported video in a format that AVFoundation cannot read: the export uses only its audio.
                if let track = try? await asset.loadTracks(withMediaType: .video).first {
                    videoTrack = track
                    videoDuration = try await track.load(.timeRange).end.seconds
                    let (naturalSize, transform, rate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
                    let shown = naturalSize.applying(transform)
                    videoSize = CGSize(width: abs(shown.width), height: abs(shown.height))
                    videoTransform = transform
                    if rate > 0 { frameRate = rate }
                }
            }
            var audio: [LoadedExportSource.Audio] = []
            for audioSource in source.audio {
                let asset = AVURLAsset(url: audioSource.url)
                guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                    throw VideoExportError.unreadable(audioSource.url.lastPathComponent)
                }
                let duration = try await track.load(.timeRange).end.seconds
                audio.append(.init(asset: asset, track: track, source: audioSource, duration: duration))
            }
            var loaded = source
            let audioEnd = audio.map { $0.source.offset + $0.duration }.max() ?? 0
            let mediaDuration = videoTrack != nil ? videoDuration : audioEnd
            if mediaDuration > 0 { loaded.duration = mediaDuration }
            guard videoTrack != nil || !audio.isEmpty else { continue }
            result.append(LoadedExportSource(source: loaded, videoAsset: videoAsset, video: videoTrack, videoDuration: videoDuration,
                                             videoSize: videoSize, videoTransform: videoTransform, frameRate: frameRate, audio: audio))
        }
        guard !result.isEmpty else { throw VideoExportError.noMedia }
        return result
    }

    /// Speakers that have an audio track in at least one recording.
    static func speakers(_ sources: [LoadedExportSource]) -> [Speaker] {
        let present = Set(sources.flatMap { $0.audio.map(\.source.speaker) })
        return Speaker.allCases.filter(present.contains)
    }

    struct Composition {
        let asset: AVMutableComposition
        let audioMix: AVMutableAudioMix
        /// The composition track of each speaker, for a change of the volume.
        let audioTracks: [Speaker: AVMutableCompositionTrack]
        let hasVideo: Bool
        /// The crop of the picture, or `nil` for the whole picture.
        let videoComposition: AVVideoComposition?
    }

    /// Size of the first picture in the session: the reference for the crop.
    static func referenceSize(_ sources: [LoadedExportSource]) -> CGSize? {
        sources.first { $0.video != nil && $0.videoSize.width > 0 }?.videoSize
    }

    /// Builds the composition of the segments.
    /// - Parameter excludeTracks: `true` for the export: a track that the user turned off is not in the file.
    ///   The preview keeps all tracks and sets the volume to 0.
    static func composition(_ sources: [LoadedExportSource], segments: [VideoExport.Segment],
                            options: VideoExportOptions, crop: VideoCrop = .full, excludeTracks: Bool) throws -> Composition {
        let composition = AVMutableComposition()
        let hasVideo = segments.contains { sources[$0.source].video != nil }
        let videoTrack = hasVideo ? composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
        var audioTracks: [Speaker: AVMutableCompositionTrack] = [:]
        for speaker in speakers(sources) where !excludeTracks || options.includes(speaker) {
            audioTracks[speaker] = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        }

        var transformSet = false
        for segment in segments {
            let source = sources[segment.source]
            if let videoTrack, let track = source.video {
                let duration = min(segment.duration, source.videoDuration - segment.sourceStart)
                if duration > 0.01 {
                    try insert(track, from: segment.sourceStart, duration: duration, at: segment.outputStart, into: videoTrack)
                    if !transformSet {
                        videoTrack.preferredTransform = track.preferredTransform
                        transformSet = true
                    }
                }
            }
            for audio in source.audio {
                guard let target = audioTracks[audio.source.speaker],
                      let placement = VideoExport.audioPlacement(segment: segment, offset: audio.source.offset, fileDuration: audio.duration)
                else { continue }
                try insert(audio.track, from: placement.fileStart, duration: placement.duration, at: placement.outputStart, into: target)
            }
        }

        let cropComposition = videoTrack.flatMap { track in
            crop.isFull ? nil : videoComposition(composition, track: track, sources: sources, segments: segments, crop: crop)
        }
        return Composition(asset: composition, audioMix: audioMix(audioTracks, options: options),
                           audioTracks: audioTracks, hasVideo: hasVideo, videoComposition: cropComposition)
    }

    /// Crops the picture. Each part is scaled to the size of the first part, so one crop fits all parts.
    /// The transform of a layer instruction uses the top left corner as the origin.
    private static func videoComposition(_ composition: AVMutableComposition, track: AVMutableCompositionTrack,
                                         sources: [LoadedExportSource], segments: [VideoExport.Segment],
                                         crop: VideoCrop) -> AVVideoComposition? {
        guard let reference = referenceSize(sources) else { return nil }
        let pixels = crop.pixels(width: reference.width, height: reference.height)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        for segment in segments {
            let source = sources[segment.source]
            guard source.video != nil, source.videoSize.width > 0, source.videoSize.height > 0 else { continue }
            let scale = CGAffineTransform(scaleX: reference.width / source.videoSize.width,
                                          y: reference.height / source.videoSize.height)
            let transform = source.videoTransform
                .concatenating(scale)
                .concatenating(CGAffineTransform(translationX: -pixels.x, y: -pixels.y))
            layer.setTransform(transform, at: time(segment.outputStart))
        }
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
        instruction.layerInstructions = [layer]
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = CGSize(width: pixels.width, height: pixels.height)
        let rate = sources.first { $0.video != nil }?.frameRate ?? 30
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, rate.rounded())))
        videoComposition.instructions = [instruction]
        return videoComposition
    }

    /// Inserts a time range. Before it, the track gets an empty range up to `at`, so later pieces keep their place.
    private static func insert(_ track: AVAssetTrack, from: Double, duration: Double, at: Double,
                               into target: AVMutableCompositionTrack) throws {
        let start = time(at)
        let end = target.timeRange.end
        if end.isValid, CMTimeCompare(start, end) > 0 {
            target.insertEmptyTimeRange(CMTimeRange(start: end, end: start))
        }
        try target.insertTimeRange(CMTimeRange(start: time(from), duration: time(duration)), of: track, at: start)
    }

    /// Mix of the volumes. A track that is off gets the volume 0. The preview sets a new mix at each change.
    static func audioMix(_ tracks: [Speaker: AVMutableCompositionTrack], options: VideoExportOptions) -> AVMutableAudioMix {
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.map { speaker, track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(options.includes(speaker) ? options.volume(speaker) : 0, at: .zero)
            return parameters
        }
        return mix
    }

    /// File type of the export: MPEG-4 video, or M4A when no recording in the range has a video.
    static func fileExtension(hasVideo: Bool) -> String { hasVideo ? "mp4" : "m4a" }

    /// Exports the composition to `url`. An existing file is replaced. `progress` gets 0…1.
    static func export(_ composition: Composition, quality: VideoExportQuality, to url: URL,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let preset = composition.hasVideo ? quality.preset : AVAssetExportPresetAppleM4A
        guard let session = AVAssetExportSession(asset: composition.asset, presetName: preset) else {
            throw VideoExportError.exportUnavailable
        }
        session.audioMix = composition.audioMix
        session.videoComposition = composition.videoComposition
        // The file appears only when it is complete. A cancelled or failed export leaves nothing.
        let temporary = url.deletingLastPathComponent()
            .appending(path: ".\(url.deletingPathExtension().lastPathComponent).exporting.\(url.pathExtension)")
        try? FileManager.default.removeItem(at: temporary)
        nonisolated(unsafe) let exportSession = session
        let watcher = Task {
            for await state in exportSession.states(updateInterval: 0.5) {
                if case .exporting(let exportProgress) = state { progress(exportProgress.fractionCompleted) }
            }
        }
        defer { watcher.cancel() }
        do {
            try await exportSession.export(to: temporary, as: composition.hasVideo ? .mp4 : .m4a)
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw VideoExportError.failed(error.localizedDescription)
        }
    }
}
