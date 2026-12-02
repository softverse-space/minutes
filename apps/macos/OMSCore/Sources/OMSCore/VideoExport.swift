import Foundation

/// The timeline of a video export (ADR-0038).
///
/// The export uses the combined timeline of the session, the same as the transcript (ADR-0029).
/// A range on this timeline becomes one segment per part. The breaks between the parts are not in the output.
/// The app builds the AVFoundation composition from the segments. This type has no AVFoundation code, so it is testable.
public enum VideoExport {
    /// One audio track of a recording.
    public struct AudioSource: Sendable, Hashable {
        public var url: URL
        public var speaker: Speaker
        /// Seconds between the video start and the first audio sample. The audio sample at file time `t`
        /// plays at recording time `t + offset`.
        public var offset: Double

        public init(url: URL, speaker: Speaker, offset: Double) {
            self.url = url
            self.speaker = speaker
            self.offset = offset
        }
    }

    /// One recording: the session without parts, or one part.
    public struct Source: Sendable, Hashable {
        /// Part number, or `nil` for a session without parts.
        public var number: Int?
        public var video: URL?
        public var audio: [AudioSource]
        /// Start on the combined timeline.
        public var timelineStart: Double
        /// Length of the recording in seconds. The app replaces it with the length of the media files.
        public var duration: Double

        public init(number: Int?, video: URL?, audio: [AudioSource], timelineStart: Double, duration: Double) {
            self.number = number
            self.video = video
            self.audio = audio
            self.timelineStart = timelineStart
            self.duration = duration
        }

        public var timelineEnd: Double { timelineStart + duration }
    }

    /// One continuous piece of the output.
    public struct Segment: Sendable, Hashable {
        /// Index in the list of sources.
        public var source: Int
        /// Start inside the recording (recording time, the video timeline).
        public var sourceStart: Double
        public var duration: Double
        /// Start in the output file.
        public var outputStart: Double
        /// Start on the combined timeline.
        public var timelineStart: Double

        public init(source: Int, sourceStart: Double, duration: Double, outputStart: Double, timelineStart: Double) {
            self.source = source
            self.sourceStart = sourceStart
            self.duration = duration
            self.outputStart = outputStart
            self.timelineStart = timelineStart
        }

        public var outputEnd: Double { outputStart + duration }
        public var timelineEnd: Double { timelineStart + duration }
    }

    /// Recordings of the session whose files exist, in time order. Empty when the media was removed.
    public static func sources(_ folder: SessionFolder, _ metadata: SessionMetadata) -> [Source] {
        guard metadata.mediaRemovedAt == nil else { return [] }
        func existing(_ url: URL) -> URL? { FileManager.default.fileExists(atPath: url.path) ? url : nil }
        func audio(_ tracks: [AudioTrackInfo], in base: URL) -> [AudioSource] {
            tracks.compactMap { track in
                existing(base.appending(path: track.file)).map { AudioSource(url: $0, speaker: track.speaker, offset: track.offset) }
            }
        }

        guard metadata.hasParts else {
            let video = metadata.video.flatMap { _ in existing(folder.videoURL(metadata)) }
            let tracks = audio(metadata.audioTracks, in: folder.url)
            guard video != nil || !tracks.isEmpty else { return [] }
            return [Source(number: nil, video: video, audio: tracks, timelineStart: 0, duration: metadata.duration ?? 0)]
        }
        return metadata.parts.compactMap { part in
            let video = part.video.flatMap { _ in existing(folder.partVideoURL(part)) }
            let tracks = audio(part.audioTracks, in: folder.partURL(part))
            guard video != nil || !tracks.isEmpty else { return nil }
            return Source(number: part.number, video: video, audio: tracks,
                          timelineStart: metadata.partOffset(part), duration: part.duration ?? 0)
        }
    }

    /// End of the last recording on the combined timeline.
    public static func timelineEnd(_ sources: [Source]) -> Double {
        sources.map(\.timelineEnd).max() ?? 0
    }

    /// Segments of the range `from…to` on the combined timeline. Breaks between the parts are left out.
    /// Pieces shorter than 10 ms are left out too: they only add a cut.
    public static func segments(_ sources: [Source], from: Double, to: Double) -> [Segment] {
        var result: [Segment] = []
        var output = 0.0
        for (index, source) in sources.enumerated() {
            let start = max(from, source.timelineStart)
            let end = min(to, source.timelineEnd)
            guard end - start >= 0.01 else { continue }
            result.append(Segment(source: index, sourceStart: start - source.timelineStart, duration: end - start,
                                  outputStart: output, timelineStart: start))
            output += end - start
        }
        return result
    }

    /// Length of the output.
    public static func outputDuration(_ segments: [Segment]) -> Double {
        segments.last?.outputEnd ?? 0
    }

    /// Position in the output for a time on the combined timeline. A time in a break gives the start of the next part.
    public static func outputTime(forTimeline time: Double, in segments: [Segment]) -> Double {
        for segment in segments {
            if time < segment.timelineStart { return segment.outputStart }
            if time < segment.timelineEnd { return segment.outputStart + (time - segment.timelineStart) }
        }
        return outputDuration(segments)
    }

    /// Time on the combined timeline for a position in the output.
    public static func timelineTime(forOutput time: Double, in segments: [Segment]) -> Double {
        guard let first = segments.first else { return 0 }
        if time <= first.outputStart { return first.timelineStart }
        for segment in segments where time < segment.outputEnd {
            return segment.timelineStart + (time - segment.outputStart)
        }
        return segments.last.map(\.timelineEnd) ?? 0
    }

    /// Where the audio of one track goes in the output, for one segment.
    public struct AudioPlacement: Sendable, Hashable {
        /// Start inside the audio file.
        public var fileStart: Double
        public var duration: Double
        /// Start in the output.
        public var outputStart: Double
    }

    /// Places the part of the audio file that plays during the segment. The audio file starts `offset` seconds
    /// after the video and can end before or after it. Returns `nil` when the track has no sound in the segment.
    public static func audioPlacement(segment: Segment, offset: Double, fileDuration: Double) -> AudioPlacement? {
        // Recording time t ↔ file time t - offset.
        let fileStart = max(0, segment.sourceStart - offset)
        let fileEnd = min(fileDuration, segment.sourceStart + segment.duration - offset)
        guard fileEnd - fileStart >= 0.01 else { return nil }
        let outputStart = segment.outputStart + (fileStart + offset - segment.sourceStart)
        return AudioPlacement(fileStart: fileStart, duration: fileEnd - fileStart, outputStart: outputStart)
    }

    /// File name of the export: `2026-11-13_10-30-00_00-25-00_01-10-00.mp4`.
    public static func fileName(session: String, from: Double, to: Double, fileExtension: String) -> String {
        func stamp(_ seconds: Double) -> String { Timecode.format(seconds).replacingOccurrences(of: ":", with: "-") }
        return "\(session)_\(stamp(from))_\(stamp(to)).\(fileExtension)"
    }
}

public extension Timecode {
    /// Reads `ss`, `mm:ss` or `hh:mm:ss`, with an optional decimal part (`25:00.5`). Returns `nil` for other text.
    static func parse(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            guard !part.isEmpty, part.allSatisfy({ $0.isNumber || (isLast && $0 == ".") }),
                  let value = Double(part), value >= 0 else { return nil }
            // Minutes and seconds after the first field are below 60.
            if index > 0, value >= 60 { return nil }
            seconds = seconds * 60 + value
        }
        return seconds
    }
}

/// The part of the screen that the export keeps (ADR-0038).
///
/// Values are fractions of the picture (0…1), with the origin in the top left corner, so one crop
/// fits parts with different screen sizes.
public struct VideoCrop: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    /// The smallest crop: 5 % of the picture in each direction.
    public static let minimumSize = 0.05
    public static let full = VideoCrop(x: 0, y: 0, width: 1, height: 1)

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var isFull: Bool { self == .full }

    public enum Corner: Sendable, CaseIterable {
        case topLeading, topTrailing, bottomLeading, bottomTrailing
    }

    /// The crop moved by `dx`, `dy`. It stays inside the picture and keeps its size.
    public func moved(dx: Double, dy: Double) -> VideoCrop {
        var crop = self
        crop.x = min(max(0, x + dx), 1 - width)
        crop.y = min(max(0, y + dy), 1 - height)
        return crop
    }

    /// The crop with `corner` at `point`. The opposite corner stays. The crop stays inside the picture
    /// and keeps at least the minimum size.
    public func resized(_ corner: Corner, to point: (x: Double, y: Double)) -> VideoCrop {
        let px = min(max(0, point.x), 1)
        let py = min(max(0, point.y), 1)
        var left = x, top = y, right = x + width, bottom = y + height
        switch corner {
        case .topLeading:
            left = min(px, right - Self.minimumSize)
            top = min(py, bottom - Self.minimumSize)
        case .topTrailing:
            right = max(px, left + Self.minimumSize)
            top = min(py, bottom - Self.minimumSize)
        case .bottomLeading:
            left = min(px, right - Self.minimumSize)
            bottom = max(py, top + Self.minimumSize)
        case .bottomTrailing:
            right = max(px, left + Self.minimumSize)
            bottom = max(py, top + Self.minimumSize)
        }
        return VideoCrop(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// The crop in pixels of a picture of `width` × `height`. Width and height are even:
    /// the video encoders need it.
    public func pixels(width pictureWidth: Double, height pictureHeight: Double) -> (x: Double, y: Double, width: Double, height: Double) {
        func even(_ value: Double) -> Double { max(2, (value / 2).rounded(.down) * 2) }
        let w = even(width * pictureWidth)
        let h = even(height * pictureHeight)
        let left = min(max(0, (x * pictureWidth).rounded()), pictureWidth - w)
        let top = min(max(0, (y * pictureHeight).rounded()), pictureHeight - h)
        return (left, top, w, h)
    }
}
