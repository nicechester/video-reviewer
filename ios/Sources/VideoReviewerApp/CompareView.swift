import SwiftUI
import AVKit
import PhotosUI

struct CompareView: View {
    var initialLeft: VideoSession? = nil
    @StateObject private var controller = DualVideoController()
    @State private var activeSide: VideoSide?
    @State private var showSourceDialog = false
    @State private var showPhotosPicker = false
    @State private var showLibrarySheet = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var tempFiles: [VideoSide: URL] = [:]
    @Environment(\.dismiss) private var dismiss

    private var anyLoaded: Bool {
        controller.leftPlayer.duration != .zero || controller.rightPlayer.duration != .zero
    }

    private var bothLoaded: Bool {
        controller.leftPlayer.duration != .zero && controller.rightPlayer.duration != .zero
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    videoPanel(side: .left)
                    videoPanel(side: .right)
                }

                comparisonControls
                    .padding()
            }
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if initialLeft != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("Close")
                    }
                }
            }
            .onChange(of: pickerItem) {
                guard let item = pickerItem, let side = activeSide else { return }
                pickerItem = nil
                loadFromPhotos(item, side: side)
            }
            .photosPicker(isPresented: $showPhotosPicker, selection: $pickerItem, matching: .videos)
            .confirmationDialog("Add Video", isPresented: $showSourceDialog, titleVisibility: .visible) {
                Button("App Library") {
                    Task { try? await Task.sleep(for: .milliseconds(400)); showLibrarySheet = true }
                }
                Button("Photo Library") {
                    Task { try? await Task.sleep(for: .milliseconds(400)); showPhotosPicker = true }
                }
            }
            .sheet(isPresented: $showLibrarySheet) {
                LibraryPickerSheet { session in loadFromLibrary(session) }
            }
            .onDisappear {
                tempFiles.values.forEach { try? FileManager.default.removeItem(at: $0) }
                tempFiles.removeAll()
            }
            .task {
                if let s = initialLeft {
                    let url = VideoStorageManager.shared.videoURL(for: s)
                    if FileManager.default.fileExists(atPath: url.path), controller.beginLoading(.left) {
                        defer { controller.endLoading(.left) }
                        try? await controller.loadLeft(url: url, trim: s.trim)
                    }
                    // Opened from the replay: go straight to choosing the second video.
                    activeSide = .right
                    try? await Task.sleep(for: .milliseconds(400))
                    showSourceDialog = true
                }
            }
        }
    }

    private func showsSelection(for side: VideoSide) -> Bool {
        !controller.isSynced && bothLoaded && controller.effectiveSide == side
    }

    @ViewBuilder
    private func videoPanel(side: VideoSide) -> some View {
        let player = side == .left ? controller.leftPlayer : controller.rightPlayer
        let mirrored = side == .left ? controller.leftMirrored : controller.rightMirrored
        let isLoaded = player.duration != .zero
        let isLoading = controller.isLoading(side)
        let showSelection = showsSelection(for: side)

        ZStack {
            if isLoaded {
                CompareVideoPlayerView(player: player)
                    .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                    .accessibilityHidden(isLoading)
            } else if isLoading {
                loadingPlaceholder(side: side)
            } else {
                Button {
                    activeSide = side
                    showSourceDialog = true
                } label: {
                    VStack {
                        Image(systemName: "plus.circle.fill")
                            .font(.largeTitle)
                        Text("Add Video")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGray6))
                }
                .buttonStyle(.plain)
            }

            if isLoaded && !isLoading {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { controller.selectedSide = side }
                    .allowsHitTesting(!controller.isSynced)
                    .accessibilityLabel(side == .left ? "Left video" : "Right video")
                    .accessibilityHint("Selects this video for playback controls")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAddTraits(showSelection ? .isSelected : [])
                    .accessibilityHidden(controller.isSynced)
            }

            if isLoaded && isLoading {
                ZStack {
                    Color.black.opacity(0.4)
                    ProgressView()
                        .tint(.white)
                }
                .contentShape(Rectangle())
                .allowsHitTesting(true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(side == .left ? "Loading left video" : "Loading right video")
                .accessibilityAddTraits(.updatesFrequently)
            }

            VStack {
                HStack {
                    if isLoaded {
                        Menu {
                            Button("Replace Video") {
                                activeSide = side
                                showSourceDialog = true
                            }
                            Button("Remove Video", role: .destructive) { removeVideo(side: side) }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .padding(8)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .accessibilityLabel("Video options")
                        .disabled(isLoading)
                    }

                    Spacer()

                    if isLoaded {
                        Button {
                            if side == .left { controller.toggleLeftMirror() }
                            else { controller.toggleRightMirror() }
                        } label: {
                            Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill")
                                .padding(8)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .accessibilityLabel("Mirror video")
                        .disabled(isLoading)
                    }
                }
                .padding(8)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay {
            if showSelection {
                Rectangle()
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: showSelection)
    }

    private func loadingPlaceholder(side: VideoSide) -> some View {
        VStack {
            ProgressView()
            Text("Loading…")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGray6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(side == .left ? "Loading left video" : "Loading right video")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var comparisonControls: some View {
        VStack(spacing: 12) {
            Slider(value: Binding(
                get: { progress(of: controller.primaryPlayer) },
                set: { controller.primaryPlayer.seek(toProgress: $0) }
            ), in: 0...1)

            HStack(spacing: 12) {
                Button { controller.stepBackwardBoth() } label: {
                    Image(systemName: "backward.frame.fill")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color(.systemGray4)))
                        .foregroundStyle(.primary)
                }
                Button { controller.togglePlayPause() } label: {
                    Image(systemName: controller.primaryPlayer.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title)
                }
                Button { controller.stepForwardBoth() } label: {
                    Image(systemName: "forward.frame.fill")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color(.systemGray4)))
                        .foregroundStyle(.primary)
                }

                Spacer()

                Button {
                    controller.isSynced.toggle()
                    if controller.isSynced && bothLoaded {
                        controller.rightPlayer.seek(toProgress: progress(of: controller.leftPlayer))
                    }
                } label: {
                    Image(systemName: "link")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(controller.isSynced ? Color.accentColor : Color(.systemGray4)))
                        .foregroundStyle(controller.isSynced ? Color.white : Color.primary)
                }
                .disabled(!bothLoaded)
                .accessibilityLabel("Sync playback")
                .accessibilityValue(controller.isSynced ? "On" : "Off")
                .accessibilityAddTraits(.isToggle)
                .sensoryFeedback(.selection, trigger: controller.isSynced)

                Menu {
                    ForEach([0.1, 0.25, 0.5, 1.0], id: \.self) { rate in
                        Button("\(rate, specifier: "%.2f")x") { controller.setRate(Float(rate)) }
                    }
                } label: {
                    Text("\(controller.displayedRate, specifier: "%.2f")x")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .frame(height: 44)
                        .background(Capsule().fill(Color(.systemGray4)))
                }
                .fixedSize()
            }
            .font(.title2)
            .buttonStyle(.plain)
        }
        .disabled(!anyLoaded)
    }

    private func progress(of player: VideoPlayerController) -> Double {
        player.trimmedProgress
    }

    private func removeVideo(side: VideoSide) {
        controller.pauseBoth()
        switch side {
        case .left: controller.unloadLeft()
        case .right: controller.unloadRight()
        }
        if let url = tempFiles.removeValue(forKey: side) { try? FileManager.default.removeItem(at: url) }
    }

    private func loadFromLibrary(_ session: VideoSession) {
        guard let side = activeSide else { return }
        guard controller.beginLoading(side) else { return }
        controller.pauseBoth()
        let url = VideoStorageManager.shared.videoURL(for: session)
        Task {
            defer { controller.endLoading(side) }
            await replaceVideo(with: url, side: side, isTemp: false, trim: session.trim)
        }
    }

    private func loadFromPhotos(_ item: PhotosPickerItem, side: VideoSide) {
        guard controller.beginLoading(side) else { return }
        controller.pauseBoth()
        Task {
            defer { controller.endLoading(side) }
            guard let data = try? await item.loadTransferable(type: Data.self) else { return }
            let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
            try? data.write(to: tempURL)
            await replaceVideo(with: tempURL, side: side, isTemp: true, trim: nil)
        }
    }

    /// The caller owns the loading flag: call `controller.beginLoading(side)` before and `endLoading(side)` after.
    private func replaceVideo(with url: URL, side: VideoSide, isTemp: Bool, trim: TrimRange?) async {
        controller.pauseBoth()
        do {
            switch side {
            case .left: try await controller.loadLeft(url: url, trim: trim)
            case .right: try await controller.loadRight(url: url, trim: trim)
            }
        } catch {
            if isTemp { try? FileManager.default.removeItem(at: url) }
            return
        }
        if let previous = tempFiles.removeValue(forKey: side) { try? FileManager.default.removeItem(at: previous) }
        if isTemp { tempFiles[side] = url }
        switch side {
        case .left: controller.leftMirrored = false
        case .right: controller.rightMirrored = false
        }
        if controller.isSynced {
            let other = side == .left ? controller.rightPlayer : controller.leftPlayer
            if other.duration != .zero { other.seek(toProgress: 0) }
        }
    }
}

private struct LibraryPickerSheet: View {
    let onSelect: (VideoSession) -> Void
    @State private var sessions: [VideoSession] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if sessions.isEmpty {
                    ContentUnavailableView("No Videos", systemImage: "video.slash", description: Text("Record or import videos to get started"))
                } else {
                    List(sessions) { session in
                        Button {
                            onSelect(session)
                            dismiss()
                        } label: {
                            SessionRow(session: session)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("App Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                sessions = VideoStorageManager.shared.loadSessions().filter {
                    FileManager.default.fileExists(atPath: VideoStorageManager.shared.videoURL(for: $0).path)
                }
            }
        }
    }
}

struct CompareVideoPlayerView: UIViewControllerRepresentable {
    @ObservedObject var player: VideoPlayerController

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player.player
        vc.showsPlaybackControls = false
        vc.videoGravity = .resizeAspect
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}
