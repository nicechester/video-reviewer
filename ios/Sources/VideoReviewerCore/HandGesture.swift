import Foundation
import CoreGraphics
import CoreVideo
import ImageIO
import Vision

/// Hand gestures that start and stop recording in gesture mode.
public enum HandGesture: Equatable {
    case openPalm, fist, thumbsUp
}

/// One hand's joints in pixels. The wrist, the four fingers' knuckles and tips, and the thumb's knuckle and tip are used.
public struct HandLandmarks: Equatable {
    public struct Finger: Equatable {
        public let knuckle: CGPoint
        public let tip: CGPoint
    }

    public let wrist: CGPoint
    /// Index, middle, ring and little fingers, in that order.
    public let fingers: [Finger]
    /// The thumb, with its base knuckle. Nil when Vision could not read it.
    public let thumb: Finger?

    public init(wrist: CGPoint, fingers: [Finger], thumb: Finger? = nil) {
        self.wrist = wrist
        self.fingers = fingers
        self.thumb = thumb
    }

    /// Wrist to middle knuckle, in pixels. Used as the hand's size in the frame.
    public var size: CGFloat {
        distance(wrist, fingers[1].knuckle)
    }
}

/// A hand read from one frame, with the size of the oriented frame it came from.
public struct HandReading: Equatable {
    public let landmarks: HandLandmarks
    public let frameSize: CGSize
}

/// What the camera saw in one analysed frame. Sent to the UI so the hand size can be checked on device.
public struct HandObservation: Equatable {
    public let gesture: HandGesture?
    /// Wrist to middle knuckle as a fraction of the frame height. Nil when no hand was found.
    public let relativeSize: CGFloat?
    /// Tip-to-wrist divided by knuckle-to-wrist for index, middle, ring and little fingers. Nil when no hand was found.
    public let fingerRatios: [CGFloat]?
    /// The same ratio for the thumb. Nil when the thumb was not read.
    public let thumbRatio: CGFloat?
}

public enum HandGestureClassifier {
    /// A finger is extended when its tip is at least this many times farther from the wrist than its knuckle.
    public static let extendedRatio: CGFloat = 1.7
    /// A finger is curled when its tip is no more than this many times farther from the wrist than its knuckle.
    public static let curledRatio: CGFloat = 1.35

    /// Open palm when all four fingers are extended. With all four curled, a extended thumb is a thumbs up and
    /// no extended thumb is a fist. Anything in between is nil.
    public static func classify(_ hand: HandLandmarks) -> HandGesture? {
        guard hand.fingers.count == 4 else { return nil }
        let ratios = fingerRatios(hand)
        if ratios.allSatisfy({ $0 >= extendedRatio }) { return .openPalm }
        if ratios.allSatisfy({ $0 <= curledRatio }) {
            if let thumb = thumbRatio(hand), thumb >= extendedRatio { return .thumbsUp }
            return .fist
        }
        return nil
    }

    /// Tip-to-wrist divided by knuckle-to-wrist for the thumb, or nil when the thumb was not read.
    public static func thumbRatio(_ hand: HandLandmarks) -> CGFloat? {
        guard let thumb = hand.thumb else { return nil }
        let knuckle = distance(hand.wrist, thumb.knuckle)
        guard knuckle > 0 else { return 0 }
        return distance(hand.wrist, thumb.tip) / knuckle
    }

    /// Tip-to-wrist divided by knuckle-to-wrist for each finger. Values near 2 or more are extended, near 1 are curled.
    public static func fingerRatios(_ hand: HandLandmarks) -> [CGFloat] {
        hand.fingers.map { finger in
            let knuckle = distance(hand.wrist, finger.knuckle)
            guard knuckle > 0 else { return 0 }
            return distance(hand.wrist, finger.tip) / knuckle
        }
    }
}

/// Turns per-frame gesture readings into single events. A gesture fires once it has been held for `holdTime`,
/// must be released before it can fire again, and no event fires within `cooldown` of the previous one.
public struct GestureHoldTracker {
    public let holdTime: TimeInterval
    public let cooldown: TimeInterval

    private var current: HandGesture?
    private var heldSince: TimeInterval?
    private var fired = false
    private var lastFire: TimeInterval?

    public init(holdTime: TimeInterval = 0.5, cooldown: TimeInterval = 2.0) {
        self.holdTime = holdTime
        self.cooldown = cooldown
    }

    public mutating func process(_ gesture: HandGesture?, at time: TimeInterval) -> HandGesture? {
        guard let gesture else {
            current = nil
            heldSince = nil
            fired = false
            return nil
        }
        if gesture != current {
            current = gesture
            heldSince = time
            fired = false
            return nil
        }
        guard !fired, let since = heldSince, time - since >= holdTime else { return nil }
        if let last = lastFire, time - last < cooldown { return nil }
        fired = true
        lastFire = time
        return gesture
    }

    public mutating func reset() {
        current = nil
        heldSince = nil
        fired = false
        lastFire = nil
    }
}

public enum HandPoseDetector {
    static let minimumConfidence: Float = 0.3

    /// Reads one hand from a camera frame. `orientation` turns the frame upright for the way the phone is held.
    public static func read(_ buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> HandReading? {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first,
              let points = try? observation.recognizedPoints(.all) else { return nil }

        let width = CGFloat(CVPixelBufferGetWidth(buffer))
        let height = CGFloat(CVPixelBufferGetHeight(buffer))
        let rotated = [CGImagePropertyOrientation.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        let frameSize = rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)

        // Vision gives normalised points with the origin at the bottom-left. Scaling each axis to the frame's
        // pixel size keeps the hand's proportions, which the finger ratios depend on.
        func point(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let recognized = points[joint], recognized.confidence >= minimumConfidence else { return nil }
            return CGPoint(x: recognized.location.x * frameSize.width, y: recognized.location.y * frameSize.height)
        }

        guard let wrist = point(.wrist) else { return nil }
        let joints: [(VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName)] = [
            (.indexMCP, .indexTip), (.middleMCP, .middleTip), (.ringMCP, .ringTip), (.littleMCP, .littleTip)
        ]
        var fingers: [HandLandmarks.Finger] = []
        for (knuckleJoint, tipJoint) in joints {
            guard let knuckle = point(knuckleJoint), let tip = point(tipJoint) else { return nil }
            fingers.append(HandLandmarks.Finger(knuckle: knuckle, tip: tip))
        }
        // The thumb is optional: without it the hand still reads, but a thumbs up cannot be recognised.
        var thumb: HandLandmarks.Finger?
        if let knuckle = point(.thumbMP), let tip = point(.thumbTip) {
            thumb = HandLandmarks.Finger(knuckle: knuckle, tip: tip)
        }
        return HandReading(
            landmarks: HandLandmarks(wrist: wrist, fingers: fingers, thumb: thumb),
            frameSize: frameSize
        )
    }
}

private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    hypot(a.x - b.x, a.y - b.y)
}
