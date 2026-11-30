import AVFoundation
import Combine

public enum VideoSide: Hashable {
    case left, right
}

public final class DualVideoController: ObservableObject {
    public static let minSyncedRate: Float = 0.05
    public static let maxSyncedRate: Float = 2.0

    public static func syncedRightRate(leftRange: Double, rightRange: Double, leftRate: Float) -> Float {
        guard leftRange.isFinite, rightRange.isFinite, leftRange > 0.001, rightRange > 0.001 else { return leftRate }
        guard leftRate > 0 else { return leftRate }
        let rate = leftRate * Float(rightRange / leftRange)
        return min(max(rate, minSyncedRate), maxSyncedRate)
    }

    @Published public var isSynced = true {
        didSet {
            guard isSynced != oldValue else { return }
            if isSynced {
                applySyncedRates()
            } else {
                rightPlayer.setRate(leftPlayer.playbackRate)
            }
        }
    }
    @Published public var selectedSide: VideoSide = .left
    @Published public var leftMirrored = false
    @Published public var rightMirrored = false
    @Published public private(set) var loadingSides: Set<VideoSide> = []

    public let leftPlayer = VideoPlayerController()
    public let rightPlayer = VideoPlayerController()
    
    private var cancellables = Set<AnyCancellable>()
    private let motionEngine = MotionEngine()
    
    public init() {
        // Forward player changes (duration, play state, time) so views observing this controller refresh,
        // e.g. the "Add Video" placeholder disappears as soon as a video finishes loading.
        leftPlayer.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        rightPlayer.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        leftPlayer.$currentTime
            .dropFirst()
            .sink { [weak self] time in
                guard let self, self.isSynced else { return }
                self.syncRight(to: time)
            }
            .store(in: &cancellables)

        leftPlayer.$isPlaying
            .sink { [weak self] playing in
                guard let self, !playing, self.isSynced else { return }
                self.rightPlayer.pause()
            }
            .store(in: &cancellables)
    }
    
    private func syncRight(to time: CMTime) {
        guard rightPlayer.duration != .zero, leftPlayer.duration != .zero else { return }
        // Passed in explicitly: this sink fires before leftPlayer.currentTime is updated.
        rightPlayer.seek(toProgress: leftPlayer.trimmedProgress(for: time))
    }

    public var effectiveSide: VideoSide {
        if isSynced {
            return leftPlayer.duration != .zero ? .left : .right
        }
        let other: VideoSide = selectedSide == .left ? .right : .left
        if player(for: selectedSide).duration != .zero { return selectedSide }
        if player(for: other).duration != .zero { return other }
        return selectedSide
    }

    public var primaryPlayer: VideoPlayerController {
        player(for: effectiveSide)
    }

    public var displayedRate: Float {
        isSynced ? leftPlayer.playbackRate : primaryPlayer.playbackRate
    }

    private func player(for side: VideoSide) -> VideoPlayerController {
        side == .left ? leftPlayer : rightPlayer
    }

    private func applySyncedRates() {
        guard isSynced else { return }
        let leftRate = leftPlayer.playbackRate
        let leftRange = leftPlayer.duration != .zero ? leftPlayer.rangeDuration : 0
        let rightRange = rightPlayer.duration != .zero ? rightPlayer.rangeDuration : 0
        rightPlayer.setRate(Self.syncedRightRate(leftRange: leftRange, rightRange: rightRange, leftRate: leftRate))
    }

    public func loadLeft(url: URL, trim: TrimRange? = nil) async throws {
        try await leftPlayer.load(url: url, trim: trim)
        await MainActor.run { applySyncedRates() }
    }
    public func loadRight(url: URL, trim: TrimRange? = nil) async throws {
        try await rightPlayer.load(url: url, trim: trim)
        await MainActor.run { applySyncedRates() }
    }

    public func isLoading(_ side: VideoSide) -> Bool {
        loadingSides.contains(side)
    }

    @MainActor
    public func beginLoading(_ side: VideoSide) -> Bool {
        guard !loadingSides.contains(side) else { return false }
        loadingSides.insert(side)
        return true
    }

    @MainActor
    public func endLoading(_ side: VideoSide) {
        loadingSides.remove(side)
    }

    @MainActor
    public func unloadLeft() { leftPlayer.unload(); leftMirrored = false; applySyncedRates() }
    @MainActor
    public func unloadRight() { rightPlayer.unload(); rightMirrored = false; applySyncedRates() }

    public func playBoth() {
        guard isSynced else {
            if primaryPlayer.duration != .zero { primaryPlayer.play() }
            return
        }
        if leftPlayer.duration != .zero { leftPlayer.play() }
        if rightPlayer.duration != .zero, isSynced || leftPlayer.duration == .zero { rightPlayer.play() }
    }
    public func pauseBoth() { leftPlayer.pause(); rightPlayer.pause() }

    public func togglePlayPause() {
        guard isSynced else {
            primaryPlayer.togglePlayPause()
            return
        }
        primaryPlayer.isPlaying ? pauseBoth() : playBoth()
    }

    public func setRate(_ rate: Float) {
        guard isSynced else {
            primaryPlayer.setRate(rate)
            return
        }
        leftPlayer.setRate(rate)
        applySyncedRates()
    }

    public func stepForwardBoth() {
        guard isSynced else {
            primaryPlayer.stepForward()
            return
        }
        leftPlayer.stepForward()
        rightPlayer.stepForward()
    }

    public func stepBackwardBoth() {
        guard isSynced else {
            primaryPlayer.stepBackward()
            return
        }
        leftPlayer.stepBackward()
        rightPlayer.stepBackward()
    }
    
    public func toggleLeftMirror() { leftMirrored.toggle() }
    public func toggleRightMirror() { rightMirrored.toggle() }
    
    public func mirrorTransform(for size: CGSize) -> CGAffineTransform {
        motionEngine.mirrorTransform(for: size)
    }
}
