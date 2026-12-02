import Foundation
import Testing
@testable import OMSCore

struct VideoExportTests {
    private func source(_ start: Double, _ duration: Double, number: Int? = nil) -> VideoExport.Source {
        VideoExport.Source(number: number, video: URL(filePath: "/v.mov"), audio: [], timelineStart: start, duration: duration)
    }

    @Test func oneRecordingFromMinute25ToTheEnd() {
        let sources = [source(0, 3600)]
        let segments = VideoExport.segments(sources, from: 1500, to: 3600)
        #expect(segments == [VideoExport.Segment(source: 0, sourceStart: 1500, duration: 2100, outputStart: 0, timelineStart: 1500)])
        #expect(VideoExport.outputDuration(segments) == 2100)
    }

    /// Part 1: 0–600, break 600–900, part 2: 900–1500. The break is not in the output.
    @Test func rangeOverPartsLeavesOutTheBreak() {
        let sources = [source(0, 600, number: 1), source(900, 600, number: 2)]
        let segments = VideoExport.segments(sources, from: 300, to: 1200)
        #expect(segments.count == 2)
        #expect(segments[0] == VideoExport.Segment(source: 0, sourceStart: 300, duration: 300, outputStart: 0, timelineStart: 300))
        #expect(segments[1] == VideoExport.Segment(source: 1, sourceStart: 0, duration: 300, outputStart: 300, timelineStart: 900))
        #expect(VideoExport.outputDuration(segments) == 600)
    }

    @Test func rangeInsideABreakIsEmpty() {
        let sources = [source(0, 600), source(900, 600)]
        #expect(VideoExport.segments(sources, from: 650, to: 850).isEmpty)
    }

    @Test func mapsBetweenTimelineAndOutput() {
        let sources = [source(0, 600), source(900, 600)]
        let segments = VideoExport.segments(sources, from: 0, to: 1500)
        #expect(VideoExport.outputTime(forTimeline: 100, in: segments) == 100)
        // A time in the break goes to the start of the next part.
        #expect(VideoExport.outputTime(forTimeline: 700, in: segments) == 600)
        #expect(VideoExport.outputTime(forTimeline: 1000, in: segments) == 700)
        #expect(VideoExport.outputTime(forTimeline: 5000, in: segments) == 1200)
        #expect(VideoExport.timelineTime(forOutput: 700, in: segments) == 1000)
        #expect(VideoExport.timelineTime(forOutput: 100, in: segments) == 100)
        #expect(VideoExport.timelineTime(forOutput: 9999, in: segments) == 1500)
    }

    @Test func audioThatStartsAfterTheVideo() throws {
        // The first audio sample came 0.25 s after the first video frame.
        let segment = VideoExport.Segment(source: 0, sourceStart: 0, duration: 10, outputStart: 0, timelineStart: 0)
        let placement = try #require(VideoExport.audioPlacement(segment: segment, offset: 0.25, fileDuration: 100))
        #expect(placement.fileStart == 0)
        #expect(placement.outputStart == 0.25)
        #expect(placement.duration == 9.75)
    }

    @Test func audioInTheMiddleOfTheRecording() throws {
        let segment = VideoExport.Segment(source: 1, sourceStart: 1500, duration: 60, outputStart: 300, timelineStart: 2400)
        let placement = try #require(VideoExport.audioPlacement(segment: segment, offset: 0.25, fileDuration: 3600))
        #expect(placement.fileStart == 1499.75)
        #expect(placement.outputStart == 300)
        #expect(placement.duration == 60)
    }

    @Test func audioThatEndsBeforeTheSegment() throws {
        let segment = VideoExport.Segment(source: 0, sourceStart: 50, duration: 100, outputStart: 0, timelineStart: 50)
        let placement = try #require(VideoExport.audioPlacement(segment: segment, offset: 0, fileDuration: 120))
        #expect(placement.fileStart == 50)
        #expect(placement.duration == 70)
        #expect(VideoExport.audioPlacement(segment: segment, offset: 0, fileDuration: 40) == nil)
    }

    @Test func sourcesOfASessionWithParts() throws {
        let root = try TemporaryDirectory()
        let folder = SessionFolder(url: root.url.appending(path: "s"))
        try folder.createDirectories()
        var metadata = SessionMetadata(startedAt: Date(timeIntervalSince1970: 0), timeZone: .utc)
        var first = SessionPart(folder: "parts/01", startedAt: Date(timeIntervalSince1970: 0), origin: .recorded)
        first.endedAt = Date(timeIntervalSince1970: 600)
        first.video = "recording.mov"
        first.audioTracks = [AudioTrackInfo(file: "audio/mic.m4a", speaker: .me, offset: 0.2)]
        var second = SessionPart(folder: "parts/02", startedAt: Date(timeIntervalSince1970: 900), origin: .continued)
        second.endedAt = Date(timeIntervalSince1970: 1500)
        second.audioTracks = [AudioTrackInfo(file: "audio/system.m4a", speaker: .others, offset: 0)]
        var third = SessionPart(folder: "parts/03", startedAt: Date(timeIntervalSince1970: 2000), origin: .continued)
        third.endedAt = Date(timeIntervalSince1970: 2100)
        third.video = "recording.mov"
        metadata.parts = [first, second, third]
        metadata.endedAt = third.endedAt
        for file in ["parts/01/recording.mov", "parts/01/audio/mic.m4a", "parts/02/audio/system.m4a"] {
            let url = folder.url.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }

        let sources = VideoExport.sources(folder, metadata)
        // Part 3 has no files on the disk.
        #expect(sources.count == 2)
        #expect(sources[0].video?.lastPathComponent == "recording.mov")
        #expect(sources[0].audio == [VideoExport.AudioSource(url: folder.url.appending(path: "parts/01/audio/mic.m4a"), speaker: .me, offset: 0.2)])
        #expect(sources[1].video == nil)
        #expect(sources[1].timelineStart == 900)
        #expect(sources[1].duration == 600)
        #expect(VideoExport.timelineEnd(sources) == 1500)

        metadata.mediaRemovedAt = Date()
        #expect(VideoExport.sources(folder, metadata).isEmpty)
    }

    @Test func fileName() {
        #expect(VideoExport.fileName(session: "2026-11-13_10-30-00", from: 1500, to: 3723.4, fileExtension: "mp4")
                == "2026-11-13_10-30-00_00-25-00_01-02-03.mp4")
    }

    @Test(arguments: [
        ("25:00", 1500.0), ("1:05:30", 3930.0), ("90", 90.0), (" 2:03.5 ", 123.5), ("0:00", 0.0),
    ])
    func parsesTimecodes(text: String, seconds: Double) {
        #expect(Timecode.parse(text) == seconds)
    }

    @Test(arguments: ["", "abc", "1:2:3:4", "10:75", "-5", "1::2", "1.5:00"])
    func rejectsWrongTimecodes(text: String) {
        #expect(Timecode.parse(text) == nil)
    }
}

struct VideoCropTests {
    @Test func movedStaysInsideThePicture() {
        let crop = VideoCrop(x: 0.5, y: 0.5, width: 0.4, height: 0.4)
        #expect(crop.moved(dx: 0.3, dy: -0.8) == VideoCrop(x: 0.6, y: 0, width: 0.4, height: 0.4))
    }

    @Test func resizedKeepsTheOppositeCorner() {
        let crop = VideoCrop.full.resized(.topLeading, to: (0.25, 0.5))
        #expect(crop == VideoCrop(x: 0.25, y: 0.5, width: 0.75, height: 0.5))
        let wide = crop.resized(.bottomTrailing, to: (2, 0.75))
        #expect(wide == VideoCrop(x: 0.25, y: 0.5, width: 0.75, height: 0.25))
    }

    @Test func resizedKeepsTheMinimumSize() {
        let crop = VideoCrop(x: 0.2, y: 0.2, width: 0.5, height: 0.5).resized(.bottomTrailing, to: (0, 0))
        #expect(abs(crop.width - VideoCrop.minimumSize) < 1e-9)
        #expect(abs(crop.height - VideoCrop.minimumSize) < 1e-9)
        #expect(crop.x == 0.2 && crop.y == 0.2)
    }

    @Test func pixelsAreEvenAndInsideThePicture() {
        let pixels = VideoCrop(x: 0.5, y: 0.25, width: 0.5, height: 0.5).pixels(width: 1921, height: 1081)
        #expect(pixels.width == 960)
        #expect(pixels.height == 540)
        #expect(pixels.x + pixels.width <= 1921)
        #expect(pixels.y + pixels.height <= 1081)
        let full = VideoCrop.full.pixels(width: 1920, height: 1200)
        #expect(full == (0, 0, 1920, 1200))
    }
}
