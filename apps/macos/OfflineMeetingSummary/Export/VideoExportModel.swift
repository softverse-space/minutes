import AVFoundation
import OMSCore
import SwiftUI

/// State of the export window of one session (ADR-0038).
///
/// All times in this model are on the combined timeline of the session, the same as in the transcript.
/// The preview plays the whole session without the breaks between the parts.
@MainActor
@Observable
final class VideoExportModel {
    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    enum ExportState: Equatable {
        case idle
        case running(Double?)
        case done(URL)
        case failed(String)
        case cancelled
    }

    let session: SessionFolder
    private(set) var loadState: LoadState = .loading
    private(set) var exportState: ExportState = .idle
    let player = AVPlayer()

    /// End of the last recording on the combined timeline.
    private(set) var timelineEnd: Double = 0
    /// Recordings on the combined timeline, for the breaks in the range bar.
    private(set) var recordings: [ClosedRange<Double>] = []
    private(set) var speakers: [Speaker] = []
    private(set) var isImported = false
    private(set) var hasVideo = false
    private(set) var transcript: [TranscriptSegment] = []
    /// The playback position.
    private(set) var playhead: Double = 0

    var from: Double = 0 { didSet { if from > to { to = from } } }
    var to: Double = 0 { didSet { if to < from { from = to } } }
    var options = VideoExportOptions() { didSet { optionsChanged(oldValue) } }
    /// The export keeps only this part of the picture while `cropEnabled` is on.
    var crop = VideoCrop.full
    var cropEnabled = false
    /// Size of the first picture of the session, the reference for the crop. `nil` without video.
    private(set) var videoSize: CGSize?

    @ObservationIgnored private var sources: [LoadedExportSource] = []
    /// Segments of the whole session: the timeline of the preview.
    @ObservationIgnored private var previewSegments: [VideoExport.Segment] = []
    @ObservationIgnored private var preview: VideoExporter.Composition?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var exportTask: Task<Void, Never>?

    init(session: SessionFolder) {
        self.session = session
    }

    var selectionDuration: Double {
        VideoExport.outputDuration(VideoExport.segments(sources.map(\.source), from: from, to: to))
    }

    var isExporting: Bool {
        if case .running = exportState { return true }
        return false
    }

    var suggestedFileName: String {
        VideoExport.fileName(session: session.name, from: from, to: to,
                             fileExtension: VideoExporter.fileExtension(hasVideo: rangeHasVideo))
    }

    /// `true` when a recording with a video is in the selected range. Else the export is an M4A file.
    var rangeHasVideo: Bool {
        VideoExport.segments(sources.map(\.source), from: from, to: to).contains { sources[$0.source].video != nil }
    }

    // MARK: Loading

    func load() async {
        do {
            let metadata = try session.loadMetadata()
            isImported = metadata.isImported
            let found = VideoExport.sources(session, metadata)
            guard !found.isEmpty else { throw VideoExportError.noMedia }
            sources = try await VideoExporter.load(found)
            let timeline = sources.map(\.source)
            timelineEnd = VideoExport.timelineEnd(timeline)
            recordings = timeline.map { $0.timelineStart...$0.timelineEnd }
            speakers = VideoExporter.speakers(sources)
            hasVideo = sources.contains { $0.video != nil }
            videoSize = VideoExporter.referenceSize(sources)
            from = 0
            to = timelineEnd
            transcript = loadTranscript()
            previewSegments = VideoExport.segments(timeline, from: 0, to: timelineEnd)
            let composition = try VideoExporter.composition(sources, segments: previewSegments, options: options, excludeTracks: false)
            preview = composition
            let item = AVPlayerItem(asset: composition.asset)
            item.audioMix = composition.audioMix
            player.replaceCurrentItem(with: item)
            observePlayer()
            loadState = .ready
        } catch {
            loadState = .failed(error.localizedDescription)
        }
    }

    private func loadTranscript() -> [TranscriptSegment] {
        guard let data = try? Data(contentsOf: session.transcriptURL("json")),
              let transcript = try? JSONDecoder().decode(Transcript.self, from: data) else { return [] }
        return transcript.segments
    }

    private func observePlayer() {
        let interval = CMTime(value: 1, timescale: 10)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, time.isNumeric else { return }
                self.playhead = VideoExport.timelineTime(forOutput: time.seconds, in: self.previewSegments)
            }
        }
    }

    /// Stops the playback and the export. The window calls it when it closes.
    func close() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        exportTask?.cancel()
    }

    // MARK: Playback and range

    func seek(to time: Double) {
        let clamped = min(max(0, time), timelineEnd)
        playhead = clamped
        let output = VideoExport.outputTime(forTimeline: clamped, in: previewSegments)
        player.seek(to: CMTime(seconds: output, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func togglePlayback() {
        if player.timeControlStatus == .playing { player.pause() } else { player.play() }
    }

    func setStartToPlayhead() { from = min(playhead, timelineEnd) }
    func setEndToPlayhead() { to = min(playhead, timelineEnd) }

    /// Plays the first seconds of the selection: a quick check of the start.
    func playSelection() {
        seek(to: from)
        player.play()
    }

    private func optionsChanged(_ old: VideoExportOptions) {
        guard let preview, options != old else { return }
        player.currentItem?.audioMix = VideoExporter.audioMix(preview.audioTracks, options: options)
    }

    /// The crop that the export uses.
    var effectiveCrop: VideoCrop { cropEnabled ? crop : .full }

    /// Size of the exported picture before the quality preset scales it.
    var croppedPixelSize: (width: Int, height: Int)? {
        guard let videoSize else { return nil }
        let pixels = effectiveCrop.pixels(width: videoSize.width, height: videoSize.height)
        return (Int(pixels.width), Int(pixels.height))
    }

    // MARK: Export

    /// Exports the selected range to `url`. `begin` reserves the session, `end` gives it back.
    func export(to url: URL, begin: () -> Bool, end: @escaping @MainActor () -> Void) {
        guard !isExporting else { return }
        guard begin() else {
            exportState = .failed(String(localized: "Another job uses this session now. Wait until it ends."))
            return
        }
        player.pause()
        exportState = .running(nil)
        let segments = VideoExport.segments(sources.map(\.source), from: from, to: to)
        let options = options
        let crop = effectiveCrop
        let sources = sources
        exportTask = Task { [weak self] in
            defer { end() }
            do {
                guard !segments.isEmpty else { throw VideoExportError.emptyRange }
                let composition = try VideoExporter.composition(sources, segments: segments, options: options,
                                                                crop: crop, excludeTracks: true)
                let progressTarget = WeakModel(self)
                try await VideoExporter.export(composition, quality: options.quality, to: url) { value in
                    Task { @MainActor in
                        guard let model = progressTarget.model, model.isExporting else { return }
                        model.exportState = .running(value)
                    }
                }
                self?.exportState = .done(url)
            } catch is CancellationError {
                self?.exportState = .cancelled
            } catch {
                self?.exportState = .failed(error.localizedDescription)
            }
        }
    }

    func cancelExport() { exportTask?.cancel() }
}

/// A weak reference that a `@Sendable` progress closure can keep.
private final class WeakModel: Sendable {
    nonisolated(unsafe) weak var model: VideoExportModel?
    init(_ model: VideoExportModel?) { self.model = model }
}
