import AVFoundation
import Combine

public final class VideoPlayerController: ObservableObject {
    @Published public var currentTime: CMTime = .zero
    @Published public var duration: CMTime = .zero
    @Published public var isPlaying = false
    // Replays default to slow motion.
    @Published public var playbackRate: Float = ReplaySpeedParser.defaultRate
    @Published public private(set) var trim: TrimRange?
    /// The video's displayed size, with rotation applied. `.zero` when nothing is loaded.
    @Published public private(set) var videoSize: CGSize = .zero
    // Only turned off while editing markers, so the whole clip can be scrubbed.
    @Published public var enforcesTrim = true {
        didSet { applyForwardEndTime() }
    }
    /// Called once when playback reaches the end of the clip. Not called on `load` or `unload`.
    public var onPlaybackEnded: (() -> Void)?

    public let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var asset: AVAsset?
    private var videoTrack: AVAssetTrack?

    private var loadedFrameRate: Float = 30
    public var frameRate: Float { loadedFrameRate }
    public var frameDuration: CMTime { CMTime(value: 1, timescale: CMTimeScale(frameRate)) }

    private static let timeEpsilon = 0.001
    private static let timescale: CMTimeScale = 60000

    public init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            self?.publishPlaybackTime(time)
        }
    }

    deinit {
        if let observer = timeObserver { player.removeTimeObserver(observer) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    private var effectiveTrim: TrimRange? { enforcesTrim ? trim : nil }
    private var activeRange: TrimRange { effectiveTrim ?? TrimRange() }
    private var durationSeconds: Double { duration.seconds }

    public var rangeStart: Double { activeRange.lowerBound(duration: durationSeconds) }
    public var rangeLastFrame: Double { activeRange.lastFrameTime(duration: durationSeconds) }
    public var rangeEndBoundary: Double {
        activeRange.endBoundary(duration: durationSeconds, frameDuration: frameDuration.seconds)
    }
    public var rangeDuration: Double { rangeLastFrame - rangeStart }
    public var trimmedProgress: Double { trimmedProgress(for: currentTime) }

    public func trimmedProgress(for time: CMTime) -> Double {
        activeRange.progress(of: time.seconds, duration: durationSeconds)
    }

    public func snapToFrame(_ seconds: Double) -> Double {
        let snapped = TrimRange.snap(seconds, frameDuration: frameDuration.seconds)
        return min(max(snapped, 0), durationSeconds)
    }

    public func setTrim(_ newTrim: TrimRange?) {
        trim = newTrim?.normalized
        applyForwardEndTime()
        guard enforcesTrim, durationSeconds > 0 else { return }
        let now = currentTime.seconds
        let clamped = activeRange.clamp(now, duration: durationSeconds)
        if clamped != now {
            seek(to: CMTime(seconds: clamped, preferredTimescale: Self.timescale), precise: true)
        }
    }

    private func applyForwardEndTime() {
        guard let item = player.currentItem else { return }
        if effectiveTrim?.end != nil {
            item.forwardPlaybackEndTime = CMTime(seconds: rangeEndBoundary, preferredTimescale: Self.timescale)
        } else {
            item.forwardPlaybackEndTime = .invalid
        }
    }

    private func observePlaybackEnd(of item: AVPlayerItem) {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: nil) { [weak self] _ in
            // This notification can arrive on a background thread; publish on the main actor.
            Task { @MainActor [weak self] in self?.handlePlaybackEnd() }
        }
    }

    private func handlePlaybackEnd() {
        guard isPlaying else { return }
        isPlaying = false
        onPlaybackEnded?()
    }

    private func publishPlaybackTime(_ time: CMTime) {
        guard enforcesTrim else {
            currentTime = time
            return
        }
        let seconds = time.seconds
        if isPlaying, seconds > rangeEndBoundary + Self.timeEpsilon {
            handlePlaybackEnd()
            pause()
            seek(to: CMTime(seconds: rangeLastFrame, preferredTimescale: Self.timescale), precise: true)
            return
        }
        currentTime = seconds > rangeLastFrame
            ? CMTime(seconds: rangeLastFrame, preferredTimescale: Self.timescale)
            : time
    }

    public func load(url: URL, trim: TrimRange? = nil) async throws {
        let asset = AVURLAsset(url: url)
        // Load everything off the main thread first, then publish on the main actor.
        let loadedDuration = try await asset.load(.duration)
        let loadedTrack = try await asset.loadTracks(withMediaType: .video).first
        let rate = try await loadedTrack?.load(.nominalFrameRate) ?? 30
        var displayedSize = CGSize.zero
        if let loadedTrack {
            let natural = try await loadedTrack.load(.naturalSize)
            let transform = try await loadedTrack.load(.preferredTransform)
            let applied = natural.applying(transform)
            displayedSize = CGSize(width: abs(applied.width), height: abs(applied.height))
        }
        await MainActor.run {
            self.asset = asset
            duration = loadedDuration
            videoTrack = loadedTrack
            videoSize = displayedSize
            loadedFrameRate = rate
            self.trim = trim?.normalized
            isPlaying = false
            let item = AVPlayerItem(asset: asset)
            player.replaceCurrentItem(with: item)
            observePlaybackEnd(of: item)
            applyForwardEndTime()
            seek(to: CMTime(seconds: rangeStart, preferredTimescale: Self.timescale), precise: true)
        }
    }

    @MainActor
    public func unload() {
        pause()
        player.replaceCurrentItem(with: nil)
        asset = nil
        videoTrack = nil
        videoSize = .zero
        duration = .zero
        currentTime = .zero
        isPlaying = false
        loadedFrameRate = 30
        trim = nil
    }

    public func play() {
        let now = currentTime.seconds
        if now >= rangeLastFrame - frameDuration.seconds / 2 || now < rangeStart {
            seek(to: CMTime(seconds: rangeStart, preferredTimescale: Self.timescale), precise: true)
        }
        player.rate = playbackRate
        isPlaying = true
    }
    public func replay(rate: Float = ReplaySpeedParser.defaultRate) {
        seek(to: CMTime(seconds: rangeStart, preferredTimescale: Self.timescale), precise: true)
        setRate(rate)
        print("[VoiceCmd] replay applying rate=\(rate) playbackRate=\(playbackRate)")
        play()
        print("[VoiceCmd] replay started playbackRate=\(playbackRate) player.rate=\(player.rate) isPlaying=\(isPlaying)")
    }
    public func pause() { player.pause(); isPlaying = false }
    public func togglePlayPause() { isPlaying ? pause() : play() }

    public func setRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying { player.rate = rate }
    }

    public func seek(to time: CMTime, precise: Bool = false) {
        let tolerance: CMTime = precise ? .zero : CMTime(value: 1, timescale: 10)
        var target = time
        if enforcesTrim {
            let seconds = time.seconds
            let clamped = activeRange.clamp(seconds, duration: durationSeconds)
            if clamped != seconds {
                target = CMTime(seconds: clamped, preferredTimescale: Self.timescale)
            }
        }
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance)
        currentTime = target
    }

    public func seek(toProgress progress: Double, precise: Bool = false) {
        let seconds = activeRange.time(forProgress: progress, duration: durationSeconds)
        seek(to: CMTime(seconds: seconds, preferredTimescale: duration.timescale), precise: precise)
    }

    public func stepForward() {
        let newTime = CMTimeAdd(currentTime, frameDuration)
        if newTime.seconds <= rangeLastFrame + Self.timeEpsilon { seek(to: newTime, precise: true) }
    }

    public func stepBackward() {
        let newTime = CMTimeSubtract(currentTime, frameDuration)
        if newTime.seconds >= rangeStart - Self.timeEpsilon { seek(to: newTime, precise: true) }
    }
}
