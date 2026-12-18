import XCTest
import CoreGraphics
@testable import VideoReviewerCore

final class HandGestureClassifierTests: XCTestCase {
    /// A hand with the wrist at the origin, knuckles 1 unit away, and each fingertip `tipRatio` times as far as its knuckle.
    private func hand(tipRatios: [CGFloat]) -> HandLandmarks {
        let angles: [CGFloat] = [0.3, 0.1, -0.1, -0.3]
        let fingers = zip(tipRatios, angles).map { ratio, angle in
            HandLandmarks.Finger(
                knuckle: CGPoint(x: cos(angle), y: sin(angle)),
                tip: CGPoint(x: cos(angle) * ratio, y: sin(angle) * ratio)
            )
        }
        return HandLandmarks(wrist: .zero, fingers: fingers)
    }

    func testAllFingersExtendedIsOpenPalm() {
        XCTAssertEqual(HandGestureClassifier.classify(hand(tipRatios: [2.4, 2.5, 2.3, 2.2])), .openPalm)
    }

    func testAllFingersCurledIsFist() {
        XCTAssertEqual(HandGestureClassifier.classify(hand(tipRatios: [1.0, 1.1, 1.2, 1.0])), .fist)
    }

    func testOneCurledFingerIsNotAGesture() {
        XCTAssertNil(HandGestureClassifier.classify(hand(tipRatios: [2.4, 2.5, 2.3, 1.0])))
    }

    func testInBetweenRatiosAreNotAGesture() {
        XCTAssertNil(HandGestureClassifier.classify(hand(tipRatios: [1.5, 1.5, 1.5, 1.5])))
    }

    /// A fist with the thumb's knuckle one unit up and its tip `thumbRatio` times as far from the wrist as the knuckle.
    private func fist(thumbRatio: CGFloat) -> HandLandmarks {
        let base = hand(tipRatios: [1.0, 1.1, 1.2, 1.0])
        let thumb = HandLandmarks.Finger(knuckle: CGPoint(x: 0, y: 1), tip: CGPoint(x: 0, y: thumbRatio))
        return HandLandmarks(wrist: base.wrist, fingers: base.fingers, thumb: thumb)
    }

    func testCurledFingersWithExtendedThumbIsThumbsUp() {
        XCTAssertEqual(HandGestureClassifier.classify(fist(thumbRatio: 2.0)), .thumbsUp)
    }

    func testCurledFingersWithCurledThumbIsFist() {
        XCTAssertEqual(HandGestureClassifier.classify(fist(thumbRatio: 1.0)), .fist)
    }

    func testOpenPalmWithExtendedThumbIsStillOpenPalm() {
        var open = hand(tipRatios: [2.4, 2.5, 2.3, 2.2])
        open = HandLandmarks(
            wrist: open.wrist,
            fingers: open.fingers,
            thumb: HandLandmarks.Finger(knuckle: CGPoint(x: 0, y: 1), tip: CGPoint(x: 0, y: 2.4))
        )
        XCTAssertEqual(HandGestureClassifier.classify(open), .openPalm)
    }

    func testHandSizeIsWristToMiddleKnuckle() {
        let landmarks = hand(tipRatios: [2, 2, 2, 2])
        XCTAssertEqual(landmarks.size, 1, accuracy: 0.0001)
    }
}

final class GestureHoldTrackerTests: XCTestCase {
    func testFiresOnceAfterHoldTime() {
        var tracker = GestureHoldTracker(holdTime: 0.5, cooldown: 2.0)
        XCTAssertNil(tracker.process(.openPalm, at: 0))
        XCTAssertNil(tracker.process(.openPalm, at: 0.4))
        XCTAssertEqual(tracker.process(.openPalm, at: 0.5), .openPalm)
        XCTAssertNil(tracker.process(.openPalm, at: 0.6), "A held gesture must not fire twice")
    }

    func testChangingGestureRestartsTheHold() {
        var tracker = GestureHoldTracker(holdTime: 0.5, cooldown: 2.0)
        XCTAssertNil(tracker.process(.openPalm, at: 0))
        XCTAssertNil(tracker.process(.fist, at: 0.4))
        XCTAssertNil(tracker.process(.fist, at: 0.8))
        XCTAssertEqual(tracker.process(.fist, at: 0.9), .fist)
    }

    func testReleaseIsRequiredBeforeRefiring() {
        var tracker = GestureHoldTracker(holdTime: 0.5, cooldown: 0)
        XCTAssertNil(tracker.process(.fist, at: 0))
        XCTAssertEqual(tracker.process(.fist, at: 0.5), .fist)
        XCTAssertNil(tracker.process(nil, at: 0.6))
        XCTAssertNil(tracker.process(.fist, at: 1.0))
        XCTAssertEqual(tracker.process(.fist, at: 1.5), .fist)
    }

    func testCooldownBlocksQuickRepeats() {
        var tracker = GestureHoldTracker(holdTime: 0.5, cooldown: 2.0)
        XCTAssertNil(tracker.process(.openPalm, at: 0))
        XCTAssertEqual(tracker.process(.openPalm, at: 0.5), .openPalm)
        XCTAssertNil(tracker.process(nil, at: 0.6))
        XCTAssertNil(tracker.process(.openPalm, at: 0.7))
        XCTAssertNil(tracker.process(.openPalm, at: 1.3), "Within cooldown of the last event")
        XCTAssertEqual(tracker.process(.openPalm, at: 2.6), .openPalm, "Cooldown has passed and the palm is still held")
    }
}
