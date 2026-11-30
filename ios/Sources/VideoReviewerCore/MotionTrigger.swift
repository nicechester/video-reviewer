import Foundation
import CoreVideo

public enum MotionSensitivity: String, CaseIterable {
    case low, medium, high

    public var threshold: Double {
        switch self {
        case .low: return 0.08
        case .medium: return 0.03
        case .high: return 0.01
        }
    }
}

public struct MotionTriggerConfig {
    public let analysisInterval: TimeInterval
    public let startFrames: Int
    public let quietPeriod: TimeInterval
    public let maxClipLength: TimeInterval
    public let cooldown: TimeInterval
    public let warmup: TimeInterval
    public let pixelDeltaThreshold: Int

    public init(
        analysisInterval: TimeInterval = 0.1,
        startFrames: Int = 3,
        quietPeriod: TimeInterval = 3.0,
        maxClipLength: TimeInterval = 60,
        cooldown: TimeInterval = 2.0,
        warmup: TimeInterval = 1.0,
        pixelDeltaThreshold: Int = 20
    ) {
        self.analysisInterval = analysisInterval
        self.startFrames = startFrames
        self.quietPeriod = quietPeriod
        self.maxClipLength = maxClipLength
        self.cooldown = cooldown
        self.warmup = warmup
        self.pixelDeltaThreshold = pixelDeltaThreshold
    }

    public static let `default` = MotionTriggerConfig()
}

public struct MotionDetector {
    private var previous: [UInt8]?
    private let pixelDeltaThreshold = MotionTriggerConfig.default.pixelDeltaThreshold

    public init() {}

    /// Returns the fraction (0...1) of samples whose brightness-normalised change exceeds the pixel delta threshold.
    public mutating func score(current: [UInt8]) -> Double {
        guard !current.isEmpty else {
            previous = nil
            return 0
        }
        guard let prev = previous, prev.count == current.count else {
            previous = current
            return 0
        }

        let meanCurrent = current.reduce(0) { $0 + Int($1) } / current.count
        let meanPrevious = prev.reduce(0) { $0 + Int($1) } / prev.count

        var changed = 0
        for index in current.indices {
            let deltaCurrent = Int(current[index]) - meanCurrent
            let deltaPrevious = Int(prev[index]) - meanPrevious
            if abs(deltaCurrent - deltaPrevious) > pixelDeltaThreshold {
                changed += 1
            }
        }

        previous = current
        return Double(changed) / Double(current.count)
    }

    public mutating func reset() {
        previous = nil
    }
}

public enum MotionTriggerAction: Equatable {
    case none, startRecording, stopRecording
}

public struct MotionTrigger {
    public let config: MotionTriggerConfig
    public let threshold: Double

    private var warmupStart: TimeInterval?
    private var highCount = 0
    private var lastHighTime: TimeInterval?
    private var quietSince: TimeInterval?
    private var recordingStartTime: TimeInterval?
    private var lastStopTime: TimeInterval?
    private var recording = false

    public init(config: MotionTriggerConfig = .default, threshold: Double) {
        self.config = config
        self.threshold = threshold
    }

    public mutating func process(score: Double, at time: TimeInterval, isRecording: Bool) -> MotionTriggerAction {
        if warmupStart == nil { warmupStart = time }
        if time - (warmupStart ?? time) < config.warmup { return .none }

        guard isRecording else {
            recording = false
            recordingStartTime = nil
            quietSince = nil

            if score >= threshold {
                highCount += 1
                lastHighTime = time
            } else {
                highCount = 0
            }

            let cooledDown = lastStopTime.map { time - $0 >= config.cooldown } ?? true
            guard highCount >= config.startFrames, cooledDown else { return .none }

            recording = true
            recordingStartTime = time
            quietSince = nil
            highCount = 0
            return .startRecording
        }

        if recordingStartTime == nil { recordingStartTime = time }
        if time - (recordingStartTime ?? time) >= config.maxClipLength {
            return finishRecording(at: time)
        }

        if score >= threshold {
            quietSince = nil
            lastHighTime = time
            return .none
        }

        if quietSince == nil { quietSince = time }
        if time - (quietSince ?? time) >= config.quietPeriod {
            return finishRecording(at: time)
        }
        return .none
    }

    public mutating func reset(at time: TimeInterval) {
        warmupStart = time
        highCount = 0
        lastHighTime = nil
        quietSince = nil
        recordingStartTime = nil
        lastStopTime = nil
        recording = false
    }

    private mutating func finishRecording(at time: TimeInterval) -> MotionTriggerAction {
        recording = false
        lastStopTime = time
        quietSince = nil
        highCount = 0
        return .stopRecording
    }
}

/// Samples the luma (Y) plane of a bi-planar pixel buffer on a regular grid.
public func sampleLuma(from buffer: CVPixelBuffer, step: Int) -> [UInt8]? {
    guard CVPixelBufferIsPlanar(buffer), CVPixelBufferGetPlaneCount(buffer) > 0 else { return nil }

    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

    let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
    let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
    guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }

    let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    let sampleStep = max(1, step)
    let pixels = base.assumingMemoryBound(to: UInt8.self)

    var samples: [UInt8] = []
    samples.reserveCapacity((width / sampleStep + 1) * (height / sampleStep + 1))
    for y in Swift.stride(from: 0, to: height, by: sampleStep) {
        let row = pixels + y * bytesPerRow
        for x in Swift.stride(from: 0, to: width, by: sampleStep) {
            samples.append(row[x])
        }
    }
    return samples
}
