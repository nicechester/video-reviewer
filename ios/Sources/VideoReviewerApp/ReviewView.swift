import SwiftUI
import AVKit
import Photos
import UIKit

struct ReviewView: View {
    let session: VideoSession
    /// Set when opened from the record flow. Enables autoplay, voice on by default, and saying "ready" to return to recording.
    var onReady: (() -> Void)? = nil
    /// Set when opened from the record flow. Called when the clip ends, to return to the camera.
    var onFinished: (() -> Void)? = nil
    /// Set when a camera recording was just made by voice or gesture. Autoplays the clip and returns to the camera when it ends.
    var automatic: Bool = false
    /// The playback speed for the autoplay, from the spoken replay command. Nil keeps the current speed.
    var initialRate: Float? = nil
    @StateObject private var player = VideoPlayerController()
    @State private var voiceListener: VoiceCommandListener?
    @State private var voiceState: VoiceCommandListener.State = .idle
    @State private var voiceOn: Bool
    @State private var isVisible = false
    @StateObject private var annotations = AnnotationEngine()
    @State private var showAnnotationTools = true
    @State private var showToolStrip = false
    @Environment(\.dismiss) private var dismiss
    @State private var showCompare = false
    @State private var showDeleteConfirm = false
    @State private var trimEditing = false
    @State private var isExporting = false
    @State private var exported = false
    @State private var exportError: String?
    @State private var showPhotosDenied = false
    @State private var displayName: String?
    @State private var isFullScreen = false
    @State private var showControls = true
    @State private var topIconsExpanded = false
    @State private var isRenamingTitle = false
    @State private var renameDraft = ""
    @FocusState private var titleFocused: Bool
    @State private var pendingReplay: DispatchWorkItem?
    @State private var replayRequestedAt: Date?
    @State private var replayTail: [String] = []
    /// Set once the clip has ended in the voice flow, so voice listening stays off while control returns to the camera.
    @State private var returningToCamera = false
    /// The voice flow autoplays on appear. Listening waits until that autoplay has started.
    @State private var awaitingAutoplay: Bool

    init(session: VideoSession, onReady: (() -> Void)? = nil, onFinished: (() -> Void)? = nil, automatic: Bool = false, initialRate: Float? = nil) {
        self.session = session
        self.onReady = onReady
        self.onFinished = onFinished
        self.automatic = automatic
        self.initialRate = initialRate
        _voiceOn = State(initialValue: onReady != nil)
        _awaitingAutoplay = State(initialValue: automatic)
    }

    /// True when opened from the record flow. Only this flow autoplays and handles "ready".
    private var isVoiceFlow: Bool { onReady != nil }

    private var title: String { displayName ?? session.name }

    /// The annotation overlay over the video. Its taps collapse the action group, and in full screen a tap on
    /// empty video shows or hides the controls.
    private var annotationLayer: some View {
        AnnotationOverlay(
            engine: annotations,
            frameTime: player.currentTime.seconds,
            videoSize: player.videoSize,
            onTap: { collapseTopIcons() },
            onTapEmpty: { if isFullScreen { showControls.toggle() } }
        )
        .allowsHitTesting(showAnnotationTools)
    }

    @ViewBuilder
    private var topOverlay: some View {
        if !isFullScreen {
            topIconGroup.padding(12)
        }
    }

    @ViewBuilder
    private var bottomOverlay: some View {
        if !isFullScreen {
            circleButton(systemImage: "arrow.up.left.and.arrow.down.right", label: "Full screen") {
                showControls = true
                isFullScreen = true
            }
            .disabled(player.duration == .zero)
            .padding(12)
        }
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                ZStack {
                    VideoPlayerView(player: player)
                    annotationLayer
                    if isFullScreen { fullScreenControls }
                }
                .overlay(alignment: .topTrailing) { topOverlay }
                .overlay(alignment: .topLeading) { voiceIndicator.padding(12) }
                .overlay(alignment: .bottomTrailing) { bottomOverlay }
                .ignoresSafeArea(edges: isFullScreen ? .all : [])
                .frame(maxWidth: .infinity)
                .frame(height: isFullScreen ? nil : geo.size.height * 0.65)
                .frame(maxHeight: isFullScreen ? .infinity : nil)

                if !isFullScreen {
                    PlaybackControls(player: player, trimEditing: trimEditing)
                        .padding()
                        .contentShape(Rectangle())
                        .onTapGesture { collapseTopIcons() }
                }

                if !isFullScreen {
                    TrimControls(
                        player: player,
                        engine: annotations,
                        trimEditing: $trimEditing
                    )
                    .padding(.horizontal)
                    .padding(.bottom)
                    .contentShape(Rectangle())
                    .onTapGesture { collapseTopIcons() }
                }

                
                if !isFullScreen {
                    Spacer()
                }
            }
        }
        .overlay {
            if isExporting || exported {
                savePopup
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isExporting)
        .animation(.easeInOut(duration: 0.25), value: exported)
        .animation(.easeInOut(duration: 0.25), value: isFullScreen)
        .statusBarHidden(isFullScreen)
        .toolbar(isFullScreen ? .hidden : .automatic, for: .navigationBar, .tabBar)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { toggleVoice() } label: {
                    speakingHeadIcon
                        .frame(width: 30, height: 30)
                        .foregroundStyle(voiceOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
                .accessibilityLabel(voiceOn ? "Turn off voice commands" : "Turn on voice commands")
            }
            ToolbarItem(placement: .principal) {
                if isRenamingTitle {
                    TextField("Name", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                        .focused($titleFocused)
                        .submitLabel(.done)
                        .onSubmit { commitTitleRename() }
                        .onChange(of: titleFocused) { _, focused in
                            if !focused && isRenamingTitle { commitTitleRename() }
                        }
                } else {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .contentShape(Rectangle())
                        .onLongPressGesture {
                            renameDraft = title
                            isRenamingTitle = true
                            titleFocused = true
                        }
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityHint("Press and hold to rename")
                }
            }
        }
        .confirmationDialog("Delete this video?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                player.pause()
                player.player.replaceCurrentItem(with: nil)
                try? VideoStorageManager.shared.deleteSession(session)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showCompare) {
            CompareView(initialLeft: compareSession)
        }
        .onChange(of: annotations.trim) { _, newTrim in
            player.setTrim(newTrim)
            try? VideoStorageManager.shared.updateTrim(sessionID: session.id, trim: newTrim)
        }
        .onChange(of: showToolStrip) { _, isShowing in
            if !isShowing { annotations.clearSelection() }
        }
        .onChange(of: player.isPlaying) { _, playing in
            if playing {
                voiceListener?.stop()
            } else {
                startVoiceListening()
            }
        }
        .onChange(of: isExporting) { _, exporting in
            if exporting {
                voiceListener?.stop()
            } else {
                startVoiceListening()
            }
        }
        .onDisappear {
            if trimEditing { player.enforcesTrim = true }
            savePlaybackPosition()
            isVisible = false
            voiceListener?.stop()
            pendingReplay?.cancel()
            pendingReplay = nil
            player.onPlaybackEnded = nil
        }
        .onAppear {
            isVisible = true
            player.onPlaybackEnded = { handlePlaybackEnded() }
            if voiceListener == nil { voiceListener = makeVoiceListener() }
            startVoiceListening()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            voiceListener?.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard voiceAllowed else { return }
            startVoiceListening()
        }
        .alert("Couldn't save video", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(exportError ?? "")
        }
        .alert("Photos access needed", isPresented: $showPhotosDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow VideoReviewer to add videos to your photo library in Settings.")
        }
        .sensoryFeedback(.success, trigger: exported)
        .task {
            let fresh = VideoStorageManager.shared.loadSession(id: session.id) ?? session
            annotations.load(annotations: fresh.annotations, trim: fresh.trim)
            let url = VideoStorageManager.shared.videoURL(for: session)
            guard FileManager.default.fileExists(atPath: url.path) else {
                finishAutoplay()
                return
            }
            do {
                try await player.load(url: url, trim: fresh.trim)
                if automatic {
                    if let initialRate { player.setRate(initialRate) }
                    player.play()
                } else if let t = fresh.lastPlaybackTime {
                    player.seek(to: CMTime(seconds: t, preferredTimescale: 600), precise: true)
                }
            } catch {}
            finishAutoplay()
        }
    }

    /// Ends the wait for autoplay and lets voice listening start once the clip is not playing.
    private func finishAutoplay() {
        awaitingAutoplay = false
        startVoiceListening()
    }

    private func makeVoiceListener() -> VoiceCommandListener {
        let listener = VoiceCommandListener()
        listener.onCommand = { command in handleVoiceCommand(command) }
        listener.onWordsAfterCommand = { words in
            replayTail = words
            if pendingReplay != nil { scheduleReplay() }
        }
        listener.onStateChange = { state in voiceState = state }
        return listener
    }

    /// Listening runs only with the toggle on, while the screen is visible, and while the clip is neither
    /// playing nor being saved. Applies to both the record flow and the Library.
    private var voiceAllowed: Bool {
        voiceOn && isVisible && !player.isPlaying && !isExporting && !returningToCamera && !awaitingAutoplay
    }

    private func toggleVoice() {
        voiceOn.toggle()
        if voiceOn {
            startVoiceListening()
        } else {
            voiceListener?.stop()
        }
    }

    private func startVoiceListening() {
        guard voiceOn else { return }
        voiceListener?.requestAuthorization { granted in
            guard granted else {
                voiceOn = false
                return
            }
            guard voiceAllowed, let listener = voiceListener else { return }
            listener.start(context: { .review })
        }
    }

    private func handleVoiceCommand(_ command: VoiceCommand) {
        switch command {
        case .replay:
            guard !trimEditing, !isExporting else { return }
            // The speed words follow "replay" in the same utterance, so the clip waits for them.
            replayRequestedAt = Date()
            scheduleReplay()
        case .start:
            guard isVoiceFlow, !isExporting, !showCompare else { return }
            pendingReplay?.cancel()
            pendingReplay = nil
            voiceOn = false
            player.pause()
            voiceListener?.stop()
            onReady?()
        case .stop:
            return
        }
    }

    /// Runs when the clip reaches its end. After an automatic recording the screen hands control back to the camera,
    /// unless a modal action is in progress, in which case the clip simply stops and listening resumes.
    /// In the voice flow this also needs the voice toggle on; the gesture flow has no toggle.
    private func handlePlaybackEnded() {
        guard automatic, onFinished != nil, isVisible, !isVoiceFlow || voiceOn else { return }
        guard !trimEditing, !isExporting, !showCompare, !showDeleteConfirm, !isRenamingTitle else { return }
        returningToCamera = true
        pendingReplay?.cancel()
        pendingReplay = nil
        voiceListener?.stop()
        onFinished?()
    }

    private func scheduleReplay() {
        pendingReplay?.cancel()
        let waited = Date().timeIntervalSince(replayRequestedAt ?? Date())
        let delay = min(ReplaySpeedParser.quietPeriod, max(0, ReplaySpeedParser.maxWait - waited))
        let work = DispatchWorkItem {
            pendingReplay = nil
            guard !trimEditing, !isExporting else { return }
            let parsed = ReplaySpeedParser.rate(from: replayTail)
            let rate = parsed ?? ReplaySpeedParser.defaultRate
            print("[VoiceCmd] replay timer fired tail=\(replayTail) parsedRate=\(parsed.map { "\($0)" } ?? "nil") applying=\(rate)")
            player.replay(rate: rate)
        }
        pendingReplay = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private var videoExists: Bool {
        FileManager.default.fileExists(atPath: VideoStorageManager.shared.videoURL(for: session).path)
    }

    /// Saves the in-place title edit. Blank names are ignored and the old title is kept.
    private func commitTitleRename() {
        guard isRenamingTitle else { return }
        isRenamingTitle = false
        titleFocused = false
        guard let clean = VideoStorageManager.SessionName.validated(renameDraft) else { return }
        try? VideoStorageManager.shared.updateName(sessionID: session.id, name: clean)
        displayName = clean
    }

    private var compareSession: VideoSession {
        var copy = session
        copy.trim = annotations.trim
        return copy
    }

    private func saveAsVideo() {
        player.pause()
        isExporting = true
        let trim = annotations.trim ?? TrimRange()
        let frameDuration = player.frameDuration
        let sourceURL = VideoStorageManager.shared.videoURL(for: session)
        Task { @MainActor in
            var output: URL?
            defer {
                if let output { try? FileManager.default.removeItem(at: output) }
                isExporting = false
            }
            do {
                let exportedURL = try await VideoExporter.exportTrimmed(
                    sourceURL: sourceURL,
                    trim: trim,
                    frameDuration: frameDuration
                )
                output = exportedURL
                guard try await PhotoLibrarySaver.saveVideo(at: exportedURL) else {
                    showPhotosDenied = true
                    return
                }
                exported = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    exported = false
                }
            } catch {
                exportError = error.localizedDescription
            }
        }
    }

    /// One status chip at the top left of the video: red while listening, gray while voice waits for playback.
    @ViewBuilder
    private var voiceIndicator: some View {
        if !isFullScreen {
            if voiceState == .listening {
                voiceChip("Listening", color: .red) {
                    speakingHeadIcon.frame(width: 20, height: 20)
                }
            } else if voiceOn, player.isPlaying {
                voiceChip("Voice waits for playback", systemImage: "hourglass", color: .gray)
            }
        }
    }

    /// The voice-control icon (SF Symbol), tinted like other toolbar symbols.
    private var speakingHeadIcon: some View {
        Image(systemName: "ear.and.waveform")
            .resizable()
            .scaledToFit()
    }

    private func voiceChip(_ text: String, systemImage: String, color: Color) -> some View {
        voiceChip(text, color: color) { Image(systemName: systemImage) }
    }

    private func voiceChip<Icon: View>(_ text: String, color: Color, @ViewBuilder icon: () -> Icon) -> some View {
        Label {
            Text(text)
        } icon: {
            icon()
        }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(color.opacity(0.85), in: Capsule())
            .allowsHitTesting(false)
    }

    /// Shown in the middle of the screen while the clip is being saved, then a checkmark once it is in Photos.
    private var savePopup: some View {
        VStack(spacing: 12) {
            if isExporting {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                Text("Saving to Photos…")
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.green)
                Text("Saved to Photos")
            }
        }
        .font(.headline)
        .foregroundStyle(.white)
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 18))
        .transition(.scale.combined(with: .opacity))
        .allowsHitTesting(false)
    }

    /// Collapses the action group and hides the tool strip. Annotation mode itself stays on.
    private func collapseTopIcons() {
        topIconsExpanded = false
        showToolStrip = false
    }

    /// The video's actions at the top right of the clip. The circle expands the actions vertically beneath it.
    /// Annotate's tool row expands horizontally beside its icon.
    private var topIconGroup: some View {
        VStack(alignment: .trailing, spacing: 12) {
            Button {
                topIconsExpanded.toggle()
                if !topIconsExpanded { showToolStrip = false }
            } label: {
                Image(systemName: topIconsExpanded ? "xmark" : "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel(topIconsExpanded ? "Collapse actions" : "Expand actions")

            if topIconsExpanded {
                circleButton(systemImage: "trash", tint: .red, label: "Delete video") {
                    showDeleteConfirm = true
                }

                circleButton(systemImage: "rectangle.split.2x1", label: "Compare") {
                    player.pause()
                    showCompare = true
                }
                .disabled(!videoExists)

                circleButton(
                    systemImage: exported ? "checkmark.circle.fill" : "square.and.arrow.down",
                    tint: exported ? .green : .primary,
                    label: "Save as video to Photos"
                ) {
                    saveAsVideo()
                }
                .disabled(player.duration == .zero || isExporting)

                // The annotation tools are their own panel, to the left of the annotate icon. The panel is one
                // icon tall and widens leftward.
                HStack(spacing: 10) {
                    if showToolStrip {
                        ScrollView(.horizontal, showsIndicators: false) {
                            AnnotationToolbar(engine: annotations)
                                .padding(.horizontal, 10)
                        }
                        .frame(maxWidth: 240)
                        .frame(height: 44)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                    circleButton(
                        systemImage: "scribble.variable",
                        tint: showToolStrip ? .blue : .primary,
                        label: showToolStrip ? "Hide annotation tools" : "Annotate"
                    ) {
                        showToolStrip.toggle()
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.2), value: topIconsExpanded)
        .animation(.easeInOut(duration: 0.2), value: showToolStrip)
    }

    /// Controls over the video in full screen: exit at the top right, the annotation panel beneath it,
    /// and the play controls at the bottom. Everything stays up while annotation mode is on.
    private var fullScreenControls: some View {
        let visible = showControls
        return VStack(spacing: 0) {
            HStack(alignment: .top) {
                Spacer()
                VStack(alignment: .trailing, spacing: 12) {
                    circleButton(systemImage: "arrow.down.right.and.arrow.up.left", label: "Exit full screen") {
                        isFullScreen = false
                    }
                    annotationPanel
                }
            }
            .padding()

            Spacer()

            PlaybackControls(player: player, trimEditing: false)
                .padding()
                .background(.ultraThinMaterial)
        }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
    }

    /// The annotation tools as one circle button. Tapping it expands the tools as a column beneath it.
    private var annotationPanel: some View {
        VStack(alignment: .trailing, spacing: 12) {
            circleButton(
                systemImage: "scribble.variable",
                tint: showToolStrip ? .blue : .primary,
                label: showToolStrip ? "Collapse annotation tools" : "Expand annotation tools"
            ) {
                showToolStrip.toggle()
            }
            if showToolStrip {
                ScrollView(.vertical, showsIndicators: false) {
                    AnnotationToolbar(engine: annotations, axis: .vertical)
                        .padding(12)
                }
                .frame(maxHeight: 360)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private func circleButton(systemImage: String, tint: Color = .primary, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(label)
    }

    /// Remembers where playback stopped so the video resumes there next time. Annotations are never saved.
    private func savePlaybackPosition() {
        // A deleted clip must not be written back, or it reappears in the library.
        guard var updated = VideoStorageManager.shared.loadSession(id: session.id) else { return }
        updated.lastPlaybackTime = player.currentTime.seconds
        updated.lastPlaybackRate = player.playbackRate
        try? VideoStorageManager.shared.saveSession(updated)
    }
}

struct VideoPlayerView: UIViewControllerRepresentable {
    @ObservedObject var player: VideoPlayerController
    
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player.player
        vc.showsPlaybackControls = false
        return vc
    }
    
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}

struct PlaybackControls: View {
    @ObservedObject var player: VideoPlayerController
    let trimEditing: Bool
    @State private var sliderValue: Double = 0
    @State private var isScrubbing = false
    private static let thumbInset: CGFloat = 14

    var body: some View {
        VStack(spacing: 12) {
            Slider(value: $sliderValue, in: 0...1) { editing in
                isScrubbing = editing
                if editing {
                    player.pause()
                }
            }
            .overlay { trimTicks }
            .onChange(of: sliderValue) {
                if isScrubbing {
                    player.seek(toProgress: sliderValue)
                }
            }
            .onChange(of: player.currentTime) { syncSlider() }
            .onChange(of: player.trim) { syncSlider() }
            .onChange(of: trimEditing) { syncSlider() }

            HStack(spacing: 20) {
                Button { player.stepBackward() } label: { Image(systemName: "backward.frame.fill") }
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title)
                }
                Button { player.stepForward() } label: { Image(systemName: "forward.frame.fill") }
                
                Spacer()
                
                Menu {
                    ForEach([0.1, 0.25, 0.5, 1.0, 1.5, 2.0], id: \.self) { rate in
                        Button("\(rate, specifier: "%.2f")x") { player.setRate(Float(rate)) }
                    }
                } label: {
                    Text("\(player.playbackRate, specifier: "%.2f")x")
                        .monospacedDigit()
                }
            }
            .font(.title2)
        }
    }

    private func syncSlider() {
        if !isScrubbing && player.duration.seconds > 0 {
            sliderValue = player.trimmedProgress
        }
    }

    @ViewBuilder
    private var trimTicks: some View {
        if trimEditing, player.duration.seconds > 0 {
            GeometryReader { geo in
                if let start = player.trim?.start {
                    tick(at: start, in: geo.size)
                }
                if let end = player.trim?.end {
                    tick(at: end, in: geo.size)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func tick(at seconds: Double, in size: CGSize) -> some View {
        let span = size.width - 2 * Self.thumbInset
        let x = Self.thumbInset + CGFloat(seconds / player.duration.seconds) * span
        return Capsule()
            .fill(Color.orange)
            .frame(width: 3, height: size.height * 0.6)
            .position(x: x, y: size.height / 2)
    }
}

struct TrimControls: View {
    @ObservedObject var player: VideoPlayerController
    @ObservedObject var engine: AnnotationEngine
    @Binding var trimEditing: Bool

    private var hasDuration: Bool { player.duration.seconds > 0 }
    private var playhead: Double { player.snapToFrame(player.currentTime.seconds) }

    private var canSetStart: Bool {
        guard hasDuration else { return false }
        guard let end = engine.trim?.end else { return true }
        return playhead <= end
    }

    private var canSetEnd: Bool {
        guard hasDuration else { return false }
        guard let start = engine.trim?.start else { return true }
        return playhead >= start
    }

    private var readout: String {
        guard let trim = engine.trim else { return "Full clip" }
        let start = trim.start ?? 0
        let end = trim.end ?? player.duration.seconds
        return String(format: "Start %.2fs / End %.2fs", start, end)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Toggle(isOn: Binding(get: { trimEditing }, set: { setEditing($0) })) {
                    Label("Trim", systemImage: "scissors")
                }
                .toggleStyle(.button)
                .disabled(!hasDuration)

                Spacer()

                Text(readout)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if trimEditing {
                HStack(spacing: 8) {
                    Button("Set Start") {
                        engine.setTrim(TrimRange(start: playhead, end: engine.trim?.end))
                    }
                    .disabled(!canSetStart)

                    Button("Set End") {
                        engine.setTrim(TrimRange(start: engine.trim?.start, end: playhead))
                    }
                    .disabled(!canSetEnd)

                    Button("Clear markers") { engine.clearTrim() }
                        .disabled(engine.trim == nil)

                    Button("Undo", systemImage: "arrow.uturn.backward") { engine.undo() }
                        .disabled(!engine.canUndo)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Preview") { preview() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasDuration)
            }

        }
    }

    private func setEditing(_ on: Bool) {
        if on {
            player.pause()
            player.enforcesTrim = false
        } else {
            player.enforcesTrim = true
            player.seek(to: CMTime(seconds: player.rangeStart, preferredTimescale: 60000), precise: true)
        }
        trimEditing = on
    }

    private func preview() {
        setEditing(false)
        player.play()
    }

}

private enum PhotoLibrarySaver {
    /// Returns false when the user has not granted add-only access.
    static func saveVideo(at url: URL) async throws -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
        return true
    }
}

struct AnnotationToolbar: View {
    @ObservedObject var engine: AnnotationEngine
    /// `.vertical` stacks the tools in a column, for the expandable panel in full screen.
    var axis: Axis = .horizontal

    var body: some View {
        let layout = axis == .vertical ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            ForEach(DrawingTool.allCases, id: \.self) { tool in
                Button {
                    engine.currentTool = tool
                } label: {
                    Image(systemName: icon(for: tool))
                        .foregroundStyle(engine.currentTool == tool ? .blue : .primary)
                }
            }

            Divider().frame(width: axis == .vertical ? 24 : nil, height: axis == .vertical ? nil : 24)

            ForEach(AnnotationColor.allCases, id: \.self) { color in
                Button {
                    engine.currentColor = color
                } label: {
                    Circle()
                        .fill(Color(cgColor: color.cgColor))
                        .frame(width: 24, height: 24)
                        .overlay {
                            if engine.currentColor == color {
                                Circle().stroke(.primary, lineWidth: 2)
                            }
                        }
                }
            }

            if axis == .horizontal {
                Spacer()
            }

            Button {
                engine.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .accessibilityLabel("Undo")

            Button {
                engine.clearAll()
            } label: {
                Image(systemName: "trash")
            }
            .accessibilityLabel("Clear")
        }
        .buttonStyle(.bordered)
    }

    func icon(for tool: DrawingTool) -> String {
        switch tool {
        case .pointer: "arrow.up.left"
        case .freehand: "scribble"
        case .line: "line.diagonal"
        case .circle: "circle"
        case .rectangle: "rectangle"
        case .angle: "angle"
        case .eraser: "eraser"
        }
    }
}

struct AnnotationOverlay: View {
    @ObservedObject var engine: AnnotationEngine
    let frameTime: Double
    /// Annotations live in the video's displayed rect, so they stay on the same spot of the video at any size.
    let videoSize: CGSize
    @State private var dragMode: DragMode = .none
    @State private var dragStarted = false
    @State private var dragTravel: CGFloat = 0
    @State private var isResizing = false
    @State private var isRotating = false
    @State private var gestureInterrupted = false

    private enum DragMode { case none, drawing, moving }
    private static let tapThreshold: CGFloat = 5
    
    /// The area the video fills inside `container`, aspect-fitted and centred, as AVPlayerViewController draws it.
    static func videoRect(for videoSize: CGSize, in container: CGSize) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0 else { return CGRect(origin: .zero, size: container) }
        return AVMakeRect(aspectRatio: videoSize, insideRect: CGRect(origin: .zero, size: container))
    }

    /// Called for every tap on the video.
    var onTap: (() -> Void)? = nil
    /// Called for a tap that lands on no annotation.
    var onTapEmpty: (() -> Void)? = nil

    /// Handles a tap, reporting it through `onTapEmpty` when it lands on nothing.
    private func tapped(at point: CGPoint) {
        let hit = AnnotationGeometry.hit(in: engine.annotations, at: point, pointsPerUnit: engine.pointsPerUnit)
        engine.handleTap(at: point)
        onTap?()
        if hit == nil { onTapEmpty?() }
    }

    /// Points per annotation unit: the width of the video's displayed rect. Annotations are stored as fractions of it.
    private static func unitWidth(_ rect: CGRect) -> CGFloat {
        max(rect.width, .ulpOfOne)
    }

    /// Converts a screen point to annotation units, relative to the video's displayed rect.
    private func unit(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        let scale = Self.unitWidth(rect)
        return CGPoint(x: (point.x - rect.minX) / scale, y: (point.y - rect.minY) / scale)
    }

    /// Converts a screen distance to annotation units.
    private func unit(_ size: CGSize, in rect: CGRect) -> CGSize {
        let scale = Self.unitWidth(rect)
        return CGSize(width: size.width / scale, height: size.height / scale)
    }

    var body: some View {
        GeometryReader { geo in
        let rect = Self.videoRect(for: videoSize, in: geo.size)
        Canvas { context, size in
            // Annotations are stored as fractions of the video's displayed rect. Map them to the screen here.
            let toScreen = CGAffineTransform(a: rect.width, b: 0, c: 0, d: rect.width, tx: rect.minX, ty: rect.minY)
            // Show annotations for the whole video, not only the frame they were drawn on.
            for annotation in engine.annotations {
                var path = Path()
                let shape = buildPath(&path, for: annotation.type).applying(toScreen)
                let color = Color(cgColor: annotation.color.cgColor)
                
                if annotation.id == engine.selectedID {
                    // Glow in a black-to-white gradient, so it stands out on light and dark video alike.
                    let glow = GraphicsContext.Shading.linearGradient(
                        Gradient(colors: [.white, .black]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: size.width, y: size.height)
                    )
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 5))
                        layer.stroke(shape, with: glow, lineWidth: annotation.lineWidth + 10)
                    }
                }
                context.stroke(shape, with: .color(color), lineWidth: annotation.lineWidth)
                
                if case .angle(_, let p2, _) = annotation.type,
                   let angle = engine.angleValue(for: annotation) {
                    context.draw(Text("\(Int(angle))°").font(.caption), at: p2.applying(toScreen))
                }
            }

            // Live preview of the stroke being drawn.
            if let preview = engine.inProgressType {
                var path = Path()
                context.stroke(
                    buildPath(&path, for: preview).applying(toScreen),
                    with: .color(Color(cgColor: engine.currentColor.cgColor)),
                    lineWidth: engine.lineWidth
                )
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard !isResizing, !isRotating, !gestureInterrupted else { return }
                    if !dragStarted {
                        dragStarted = true
                        dragMode = startDrag(at: unit(value.startLocation, in: rect))
                    } else {
                        dragTravel = max(dragTravel, hypot(
                            value.location.x - value.startLocation.x,
                            value.location.y - value.startLocation.y
                        ))
                        switch dragMode {
                        case .moving: engine.updateMove(translation: unit(value.translation, in: rect))
                        case .drawing: engine.continueStroke(to: unit(value.location, in: rect))
                        case .none: break
                        }
                    }
                }
                .onEnded { value in
                    defer {
                        dragMode = .none
                        dragStarted = false
                        dragTravel = 0
                        gestureInterrupted = false
                    }
                    guard !gestureInterrupted else { return }
                    let isTap = dragTravel < Self.tapThreshold
                    switch dragMode {
                    case .moving:
                        engine.updateMove(translation: isTap ? .zero : unit(value.translation, in: rect))
                        engine.endMove()
                        if isTap { tapped(at: unit(value.location, in: rect)) }
                    case .drawing:
                        if isTap {
                            engine.cancelStroke()
                            tapped(at: unit(value.location, in: rect))
                        } else {
                            engine.endStroke(frameTime: frameTime)
                        }
                    case .none:
                        tapped(at: unit(value.location, in: rect))
                    }
                }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    guard engine.selectedID != nil else { return }
                    if !isResizing {
                        isResizing = true
                        interruptDrag()
                        engine.beginResize()
                    }
                    engine.updateResize(scale: value.magnification)
                }
                .onEnded { _ in
                    isResizing = false
                    engine.endResize()
                }
        )
        .simultaneousGesture(
            RotateGesture()
                .onChanged { value in
                    guard engine.selectedID != nil else { return }
                    if !isRotating {
                        isRotating = true
                        interruptDrag()
                        engine.beginRotate()
                    }
                    engine.updateRotate(angle: CGFloat(value.rotation.radians))
                }
                .onEnded { _ in
                    isRotating = false
                    engine.endRotate()
                }
        )
        .onAppear { engine.pointsPerUnit = Self.unitWidth(rect) }
        .onChange(of: rect.width) { _, _ in engine.pointsPerUnit = Self.unitWidth(rect) }
        }
    }

    /// Stops any move or stroke in progress so a pinch or twist can take over the selection.
    private func interruptDrag() {
        gestureInterrupted = true
        switch dragMode {
        case .drawing: engine.cancelStroke()
        case .moving: engine.endMove()
        case .none: break
        }
        dragMode = .none
    }

    /// Decides once, from where the drag started, whether it moves the selection, draws, or does nothing.
    private func startDrag(at start: CGPoint) -> DragMode {
        if let selected = engine.selectedAnnotation,
           AnnotationGeometry.hitTest(selected.type, lineWidth: selected.lineWidth, at: start, pointsPerUnit: engine.pointsPerUnit) {
            engine.beginMove()
            return .moving
        }
        if engine.currentTool == .pointer {
            // The pointer selects whatever is under the finger and moves it.
            guard let hit = AnnotationGeometry.hit(in: engine.annotations, at: start, pointsPerUnit: engine.pointsPerUnit) else { return .none }
            engine.select(hit)
            engine.beginMove()
            return .moving
        }
        guard engine.currentTool != .eraser else { return .none }
        engine.beginStroke(at: start)
        return .drawing
    }
    
    func buildPath(_ path: inout Path, for type: AnnotationType) -> Path {
        switch type {
        case .freehand(let points):
            if let first = points.first {
                path.move(to: first)
                points.dropFirst().forEach { path.addLine(to: $0) }
            }
        case .line(let start, let end):
            path.move(to: start)
            path.addLine(to: end)
        case .circle(let center, let radius):
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        case .rectangle(let rect):
            path.addRect(rect)
        case .angle(let p1, let p2, let p3):
            path.move(to: p1)
            path.addLine(to: p2)
            path.addLine(to: p3)
        }
        return path
    }
}
