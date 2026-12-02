import AVKit
import OMSCore
import SwiftUI

/// The export window opens from the session detail. One window per session (ADR-0038).
enum VideoExportWindow {
    static let id = "video-export"

    /// A menu bar app is not active by itself, so its new window opens behind other apps.
    @MainActor
    static func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            let window = NSApp.windows.last { $0.identifier?.rawValue.hasPrefix(id) == true }
            window?.makeKeyAndOrderFront(nil)
            window?.orderFrontRegardless()
        }
    }
}

/// The export window: the preview on top, the settings in cards below it, the transcript on the right
/// and the export in a bar at the bottom. The cards use the same style as the popover.
struct VideoExportView: View {
    @Environment(AppModel.self) private var appModel
    @State private var model: VideoExportModel

    init(session: SessionFolder) {
        _model = State(initialValue: VideoExportModel(session: session))
    }

    var body: some View {
        Group {
            switch model.loadState {
            case .loading:
                ProgressView("Loading the recording…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView("Cannot export this session", systemImage: "film.stack",
                                       description: Text(message))
            case .ready:
                content
            }
        }
        .frame(minWidth: 900, idealWidth: 1120, minHeight: 700, idealHeight: 820)
        .navigationTitle(title)
        .task { await model.load() }
        .onDisappear { model.close() }
    }

    private var title: String {
        let item = appModel.item(for: model.session)
        let name = item.topic ?? item.metadata.map { $0.startedAt.formatted(date: .abbreviated, time: .shortened) } ?? model.session.name
        return String(localized: "Export video – \(name)")
    }

    private var content: some View {
        VStack(spacing: 0) {
            HSplitView {
                // The settings scroll when the window is too low. So no control is ever hidden behind the bar.
                ScrollView {
                    VStack(spacing: 14) {
                        preview
                        RangeCard(model: model)
                        HStack(alignment: .top, spacing: 14) {
                            if model.hasVideo {
                                PictureCard(model: model)
                            }
                            SoundCard(model: model)
                        }
                    }
                    .padding(16)
                    .disabled(model.isExporting)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(minWidth: 580, maxWidth: .infinity, maxHeight: .infinity)

                TranscriptSidebar(model: model)
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 480, maxHeight: .infinity)
            }
        }
        // The bar stays visible at every window size. The content above it gets the rest of the space.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                ExportBar(model: model)
            }
        }
    }

    private var preview: some View {
        PlayerView(player: model.player)
            .overlay {
                if model.cropEnabled, let size = model.videoSize {
                    CropOverlay(model: model, videoSize: size)
                }
            }
            .overlay {
                if !model.hasVideo {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform").font(.system(size: 34, weight: .light))
                        Text("Audio only").font(.headline)
                    }
                    .foregroundStyle(.white.opacity(0.7))
                    .allowsHitTesting(false)
                }
            }
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
            }
                        // The player shows the video with black bars, so the preview only needs a good height:
            // a part of the visible area, so the cards below stay in view.
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical) { height, _ in max(180, min(460, height * 0.45)) }
    }
}

// MARK: - Building blocks

/// The title row of a card: an icon, a title and optional controls on the right.
private struct CardHeader<Accessory: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Spacer(minLength: 8)
            accessory
        }
    }
}

private extension CardHeader where Accessory == EmptyView {
    init(title: LocalizedStringKey, systemImage: String) {
        self.init(title: title, systemImage: systemImage) { EmptyView() }
    }
}

// MARK: - Range

private struct RangeCard: View {
    @Bindable var model: VideoExportModel

    var body: some View {
        Card {
            CardHeader(title: "Range", systemImage: "timeline.selection") {
                Text(verbatim: Timecode.format(model.selectionDuration))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("Length of the selection")
                Button {
                    model.playSelection()
                } label: {
                    Label("Play selection", systemImage: "play.fill")
                }
                .controlSize(.small)
                .help("Play the selection from its start")
            }

            RangeBar(model: model)
                .frame(height: 44)

            HStack(alignment: .bottom) {
                TimeField(title: "Start", value: $model.from, limit: model.timelineEnd) {
                    Button("From the beginning", systemImage: "backward.end.fill") { model.from = 0 }
                        .help("Start at the beginning of the session")
                    Button("Use playhead", systemImage: "arrow.down.to.line") { model.setStartToPlayhead() }
                        .help("Set the start to the current position of the playback")
                }
                Spacer(minLength: 16)
                TimeField(title: "End", value: $model.to, limit: model.timelineEnd, alignment: .trailing) {
                    Button("Use playhead", systemImage: "arrow.down.to.line") { model.setEndToPlayhead() }
                        .help("Set the end to the current position of the playback")
                    Button("To the end", systemImage: "forward.end.fill") { model.to = model.timelineEnd }
                        .help("End at the end of the session")
                }
            }
        }
    }
}

// MARK: - Picture

private struct PictureCard: View {
    @Bindable var model: VideoExportModel

    var body: some View {
        Card {
            CardHeader(title: "Picture", systemImage: "crop") {
                if let size = model.croppedPixelSize {
                    Text(verbatim: "\(size.width) × \(size.height)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                        .help("Size of the picture before the export scales it")
                }
            }

            Toggle(isOn: $model.cropEnabled) {
                Text("Crop to a part of the screen")
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if model.cropEnabled {
                HStack(spacing: 8) {
                    Text("Drag the frame or its corners in the preview.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Whole screen") { model.crop = .full }
                        .controlSize(.small)
                        .disabled(model.crop.isFull)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("Quality").font(.caption).foregroundStyle(.secondary)
                Picker("Quality", selection: $model.options.quality) {
                    Text("Full HD, H.264 (plays everywhere)").tag(VideoExportQuality.fullHD)
                    Text("Recorded size, HEVC (smaller file)").tag(VideoExportQuality.original)
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - Sound

private struct SoundCard: View {
    @Bindable var model: VideoExportModel

    var body: some View {
        Card {
            CardHeader(title: "Sound", systemImage: "speaker.wave.2")
            ForEach(Array(model.speakers.enumerated()), id: \.element) { index, speaker in
                if index > 0 { Divider() }
                row(speaker)
            }
        }
    }

    private func row(_ speaker: Speaker) -> some View {
        let included = speaker == .me ? $model.options.includeMicrophone : $model.options.includeSystem
        let volume = speaker == .me ? $model.options.microphoneVolume : $model.options.systemVolume

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: icon(speaker))
                    .foregroundStyle(included.wrappedValue ? Color.accentColor : .secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title(speaker))
                Spacer()
                Text(verbatim: "\(Int((volume.wrappedValue * 100).rounded())) %")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Toggle(title(speaker), isOn: included)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            Slider(value: volume, in: 0...2) {
                Text("Volume")
            } minimumValueLabel: {
                Image(systemName: "speaker.fill").font(.caption2).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Image(systemName: "speaker.wave.3.fill").font(.caption2).foregroundStyle(.secondary)
            }
            .controlSize(.small)
            .disabled(!included.wrappedValue)
            .accessibilityLabel(Text("Volume"))
        }
    }

    private func icon(_ speaker: Speaker) -> String {
        if model.isImported { return "waveform" }
        return speaker == .me ? "mic.fill" : "speaker.wave.2.fill"
    }

    private func title(_ speaker: Speaker) -> LocalizedStringKey {
        if model.isImported { return "Audio" }
        return speaker == .me ? "Microphone" : "System audio"
    }
}

// MARK: - Export bar

/// The bar at the bottom of the window: what the file gets, the progress and the export button.
private struct ExportBar: View {
    @Environment(AppModel.self) private var appModel
    let model: VideoExportModel

    var body: some View {
        HStack(spacing: 12) {
            switch model.exportState {
            case .running(let progress):
                ProgressView(value: progress ?? 0)
                    .frame(maxWidth: 320)
                Text(progress.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? String(localized: "Preparing…"))
                    .monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { model.cancelExport() }
                    .controlSize(.large)
            case .done(let url):
                Label {
                    Text("Exported \(url.lastPathComponent)").lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Button("Open") { NSWorkspace.shared.open(url) }
                Button("Show in Finder") { appModel.reveal(url) }
                Spacer()
                exportButton
            case .failed(let message):
                Label {
                    Text(message).lineLimit(2)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Spacer()
                exportButton
            case .cancelled:
                Label("The export was cancelled.", systemImage: "xmark.circle").foregroundStyle(.secondary)
                Spacer()
                exportButton
            case .idle:
                summary
                Spacer()
                exportButton
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    /// What the file gets: length, picture size and format.
    private var summary: some View {
        HStack(spacing: 14) {
            Label(Timecode.format(model.selectionDuration), systemImage: "clock")
            if model.rangeHasVideo, let size = model.croppedPixelSize {
                Label {
                    Text(verbatim: "\(size.width) × \(size.height)")
                } icon: {
                    Image(systemName: model.cropEnabled ? "crop" : "display")
                }
            }
            Label(model.rangeHasVideo ? "MP4" : "M4A", systemImage: "doc")
        }
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
    }

    private var exportButton: some View {
        Button {
            chooseFileAndExport()
        } label: {
            Label(model.rangeHasVideo ? "Export video…" : "Export audio…", systemImage: "square.and.arrow.up")
                .padding(.horizontal, 6)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
        .disabled(model.selectionDuration < 0.5 || appModel.isBusy(model.session))
    }

    private func chooseFileAndExport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = model.suggestedFileName
        panel.allowedContentTypes = [model.rangeHasVideo ? .mpeg4Movie : .mpeg4Audio]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let session = model.session
        model.export(to: url, begin: { appModel.beginExport(session) }, end: { appModel.endExport(session) })
    }
}

// MARK: - Player

/// The AppKit player with the standard macOS controls.
/// SwiftUI `VideoPlayer` crashes in this app when its type loads (`_AVKit_SwiftUI`), so the app does not use it.
private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

// MARK: - Crop

/// A frame over the preview. The area outside the crop is dark. A drag inside the frame moves it.
/// A drag of a corner changes its size. The frame works in fractions of the picture, so it fits any window size.
private struct CropOverlay: View {
    @Bindable var model: VideoExportModel
    let videoSize: CGSize
    @State private var startCrop: VideoCrop?

    var body: some View {
        GeometryReader { geometry in
            let picture = fittedRect(in: geometry.size)
            let crop = model.crop
            let frame = CGRect(x: picture.minX + crop.x * picture.width, y: picture.minY + crop.y * picture.height,
                               width: crop.width * picture.width, height: crop.height * picture.height)
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(picture)
                    path.addRect(frame)
                }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)

                Rectangle()
                    .strokeBorder(Color.white, lineWidth: 2)
                    .background(Color.white.opacity(0.001))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .pointerStyle(.grabActive)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { drag in
                                let start = startCrop ?? model.crop
                                startCrop = start
                                model.crop = start.moved(dx: drag.translation.width / picture.width,
                                                         dy: drag.translation.height / picture.height)
                            }
                            .onEnded { _ in startCrop = nil }
                    )

                ForEach(VideoCrop.Corner.allCases, id: \.self) { corner in
                    let point = position(of: corner, in: frame)
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 12, height: 12)
                        .shadow(radius: 1)
                        .offset(x: point.x - 6, y: point.y - 6)
                        .pointerStyle(.frameResize(position: resizePosition(corner)))
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("crop"))
                                .onChanged { drag in
                                    model.crop = model.crop.resized(corner, to: (
                                        x: (drag.location.x - picture.minX) / picture.width,
                                        y: (drag.location.y - picture.minY) / picture.height))
                                }
                        )
                }
            }
            .coordinateSpace(name: "crop")
        }
        .disabled(model.isExporting)
        .accessibilityElement()
        .accessibilityLabel(Text("Crop"))
    }

    /// The rectangle of the picture in the player: the player fits the picture and keeps its aspect ratio.
    private func fittedRect(in size: CGSize) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0 else { return CGRect(origin: .zero, size: size) }
        let scale = min(size.width / videoSize.width, size.height / videoSize.height)
        let width = videoSize.width * scale, height = videoSize.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    private func position(of corner: VideoCrop.Corner, in frame: CGRect) -> CGPoint {
        switch corner {
        case .topLeading: CGPoint(x: frame.minX, y: frame.minY)
        case .topTrailing: CGPoint(x: frame.maxX, y: frame.minY)
        case .bottomLeading: CGPoint(x: frame.minX, y: frame.maxY)
        case .bottomTrailing: CGPoint(x: frame.maxX, y: frame.maxY)
        }
    }

    private func resizePosition(_ corner: VideoCrop.Corner) -> FrameResizePosition {
        switch corner {
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        }
    }
}

// MARK: - Time field

/// A time as `hh:mm:ss` with its buttons. The text applies on Return or when the field loses the focus.
private struct TimeField<Actions: View>: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let limit: Double
    var alignment: HorizontalAlignment = .leading
    @ViewBuilder var actions: Actions
    @State private var text = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                if alignment == .trailing { buttons }
                TextField(title, text: $text)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospacedDigit())
                    .multilineTextAlignment(.center)
                    .frame(width: 92)
                    .focused($focused)
                    .onSubmit(apply)
                    .overlay {
                        if invalid {
                            RoundedRectangle(cornerRadius: 5).strokeBorder(.red, lineWidth: 1.5)
                        }
                    }
                    .help("For example 25:00 or 1:05:30")
                if alignment == .leading { buttons }
            }
        }
        .onAppear { text = Timecode.format(value) }
        .onChange(of: value) { if !focused { text = Timecode.format(value) } }
        .onChange(of: focused) { if !focused { apply() } }
    }

    private var buttons: some View {
        HStack(spacing: 2) { actions }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
    }

    private func apply() {
        guard let seconds = Timecode.parse(text) else {
            invalid = true
            return
        }
        invalid = false
        value = min(seconds, limit)
        text = Timecode.format(value)
    }
}

// MARK: - Range bar

/// The whole session as a bar: the recordings, the breaks between them, the selected range with its handles
/// and the playhead. A click on the bar moves the playhead. A drag of a handle moves the start or the end.
private struct RangeBar: View {
    let model: VideoExportModel
    @State private var dragging: Handle?

    private enum Handle { case start, end }
    private let trackHeight: CGFloat = 8
    private let handleSize: CGFloat = 18

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let inset = handleSize / 2
                let width = max(1, geometry.size.width - handleSize)
                let total = max(model.timelineEnd, 0.001)
                let x = { (time: Double) in inset + CGFloat(time / total) * width }
                let midY = geometry.size.height / 2

                ZStack(alignment: .topLeading) {
                    // Recordings. The space between them is a break.
                    ForEach(Array(model.recordings.enumerated()), id: \.offset) { _, recording in
                        Capsule()
                            .fill(.quaternary)
                            .frame(width: max(2, x(recording.upperBound) - x(recording.lowerBound)), height: trackHeight)
                            .offset(x: x(recording.lowerBound), y: midY - trackHeight / 2)
                    }
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(2, x(model.to) - x(model.from)), height: trackHeight)
                        .offset(x: x(model.from), y: midY - trackHeight / 2)
                    // The playhead: a thin line with a small knob.
                    VStack(spacing: 0) {
                        Circle().fill(Color.primary).frame(width: 7, height: 7)
                        Rectangle().fill(Color.primary).frame(width: 1.5)
                    }
                    .frame(width: 7, height: geometry.size.height)
                    .offset(x: x(model.playhead) - 3.5)
                    .allowsHitTesting(false)
                    handle(at: x(model.from), midY: midY)
                    handle(at: x(model.to), midY: midY)
                }
                // The ZStack must fill the whole bar. Else a handle at the end is outside of its frame
                // and does not get the drag.
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            let time = min(max(0, Double((drag.location.x - inset) / width) * total), model.timelineEnd)
                            if dragging == nil {
                                // A press near a handle moves it. Else the press moves the playhead.
                                let near = handleSize
                                let toStart = abs(drag.startLocation.x - x(model.from))
                                let toEnd = abs(drag.startLocation.x - x(model.to))
                                if min(toStart, toEnd) < near {
                                    if abs(toStart - toEnd) < 1 {
                                        // The handles are on top of each other: the direction of the drag selects.
                                        dragging = drag.location.x < drag.startLocation.x ? .start : .end
                                        if drag.location.x == drag.startLocation.x { return }
                                    } else {
                                        dragging = toStart < toEnd ? .start : .end
                                    }
                                }
                            }
                            switch dragging {
                            case .start: model.from = min(time, model.to)
                            case .end: model.to = max(time, model.from)
                            case nil: model.seek(to: time)
                            }
                        }
                        .onEnded { _ in dragging = nil }
                )
            }
            HStack {
                Text(verbatim: Timecode.format(0))
                Spacer()
                Text(verbatim: Timecode.format(model.timelineEnd))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Selected range"))
        .accessibilityValue(Text(verbatim: "\(Timecode.format(model.from)) – \(Timecode.format(model.to))"))
    }

    private func handle(at x: CGFloat, midY: CGFloat) -> some View {
        Circle()
            .fill(.white)
            .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
            .frame(width: handleSize, height: handleSize)
            .offset(x: x - handleSize / 2, y: midY - handleSize / 2)
            .pointerStyle(.frameResize(position: .leading))
    }
}

// MARK: - Transcript

/// The transcript with times. A click plays from the segment. The buttons set the start or the end of the range.
private struct TranscriptSidebar: View {
    let model: VideoExportModel
    @State private var search = ""

    private var segments: [TranscriptSegment] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return model.transcript }
        return model.transcript.filter { $0.text.localizedStandardContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Transcript", systemImage: "text.bubble")
                .padding(.horizontal, 14)
                .padding(.top, 14)
            if model.transcript.isEmpty {
                ContentUnavailableView("No transcript", systemImage: "text.bubble",
                                       description: Text("With a transcript, you can find the start and the end by the text."))
                    .frame(maxHeight: .infinity)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Search the transcript", text: $search)
                        .textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { search = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Metrics.smallRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.smallRadius, style: .continuous)
                        .strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
                }
                .padding(.horizontal, 14)

                Text("Click a line to play it. Use the buttons to set the start or the end.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)

                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(segments, id: \.self) { segment in
                            TranscriptRow(model: model, segment: segment)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.automatic)
            }
        }
        .background(.background.secondary)
    }
}

private struct TranscriptRow: View {
    let model: VideoExportModel
    let segment: TranscriptSegment
    @State private var hovering = false

    var body: some View {
        let inRange = segment.end > model.from && segment.start < model.to
        let playing = model.playhead >= segment.start && model.playhead < segment.end

        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: Timecode.format(segment.start))
                .font(.caption.monospacedDigit())
                .foregroundStyle(inRange ? Color.accentColor : .secondary)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background((inRange ? Color.accentColor : Color.secondary).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(segment.text)
                .font(.callout)
                .foregroundStyle(inRange ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 2) {
                Button("Start here", systemImage: "arrow.right.to.line") { model.from = segment.start }
                    .help("Start the export at this segment")
                Button("End here", systemImage: "arrow.left.to.line") { model.to = segment.end }
                    .help("End the export after this segment")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(background(playing: playing), in: RoundedRectangle(cornerRadius: Metrics.smallRadius, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { model.seek(to: segment.start) }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Play from here") { model.seek(to: segment.start) }
            Divider()
            Button("Start here") { model.from = segment.start }
            Button("End here") { model.to = segment.end }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Start here")) { model.from = segment.start }
        .accessibilityAction(named: Text("End here")) { model.to = segment.end }
        .disabled(model.isExporting)
    }

    private func background(playing: Bool) -> Color {
        if playing { return Color.accentColor.opacity(0.14) }
        return hovering ? Color.primary.opacity(0.06) : .clear
    }
}
