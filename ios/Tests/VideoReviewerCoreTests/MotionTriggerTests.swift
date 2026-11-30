import XCTest
@testable import VideoReviewerCore

final class MotionDetectorTests: XCTestCase {
    private func gradientFrame(width: Int = 40, height: Int = 40) -> [UInt8] {
        (0..<(width * height)).map { UInt8($0 % 200) }
    }

    private func blockFrame(blockX: Int, width: Int = 40, height: Int = 40) -> [UInt8] {
        var frame = [UInt8](repeating: 0, count: width * height)
        for y in 5..<15 {
            for x in blockX..<(blockX + 10) {
                frame[y * width + x] = 200
            }
        }
        return frame
    }

    func testFirstFrameScoresZero() {
        var detector = MotionDetector()
        XCTAssertEqual(detector.score(current: gradientFrame()), 0)
    }

    func testIdenticalFramesScoreZero() {
        var detector = MotionDetector()
        let frame = gradientFrame()
        _ = detector.score(current: frame)
        XCTAssertEqual(detector.score(current: frame), 0)
    }

    func testUniformBrightnessShiftScoresNearZero() {
        var detector = MotionDetector()
        let frame = gradientFrame()
        _ = detector.score(current: frame)
        let brighter = frame.map { $0 &+ 30 }
        XCTAssertLessThan(detector.score(current: brighter), 0.01)
    }

    func testMovedBlockScoresAboveMediumThreshold() {
        var detector = MotionDetector()
        _ = detector.score(current: blockFrame(blockX: 5))
        let score = detector.score(current: blockFrame(blockX: 15))
        XCTAssertGreaterThan(score, MotionSensitivity.medium.threshold)
    }

    func testMismatchedLengthReturnsZero() {
        var detector = MotionDetector()
        _ = detector.score(current: gradientFrame(width: 40, height: 40))
        XCTAssertEqual(detector.score(current: gradientFrame(width: 20, height: 20)), 0)
    }

    func testResetClearsPreviousFrame() {
        var detector = MotionDetector()
        _ = detector.score(current: blockFrame(blockX: 5))
        detector.reset()
        XCTAssertEqual(detector.score(current: blockFrame(blockX: 15)), 0)
    }
}

final class MotionTriggerTests: XCTestCase {
    /// Feeds scores to a trigger while mirroring the recording state the app would report.
    private struct Driver {
        var trigger: MotionTrigger
        var recording = false
        var actions: [(time: TimeInterval, action: MotionTriggerAction)] = []

        mutating func feed(_ score: Double, tenth: Int) {
            let time = Double(tenth) / 10
            let action = trigger.process(score: score, at: time, isRecording: recording)
            switch action {
            case .startRecording: recording = true
            case .stopRecording: recording = false
            case .none: break
            }
            if action != .none { actions.append((time, action)) }
        }
    }

    private let high = 0.5
    private let low = 0.0

    private func makeDriver(_ config: MotionTriggerConfig = MotionTriggerConfig(warmup: 0)) -> Driver {
        Driver(trigger: MotionTrigger(config: config, threshold: MotionSensitivity.medium.threshold))
    }

    func testSingleSpikeDoesNotStart() {
        var driver = makeDriver()
        driver.feed(high, tenth: 0)
        for tenth in 1...20 { driver.feed(low, tenth: tenth) }
        XCTAssertTrue(driver.actions.isEmpty)
    }

    func testThreeConsecutiveHighFramesStart() {
        var driver = makeDriver()
        driver.feed(high, tenth: 0)
        driver.feed(high, tenth: 1)
        XCTAssertTrue(driver.actions.isEmpty)
        driver.feed(high, tenth: 2)
        XCTAssertEqual(driver.actions.map(\.action), [.startRecording])
    }

    func testWarmupIgnoresEarlyMotion() {
        var driver = makeDriver(MotionTriggerConfig(warmup: 1.0))
        for tenth in 0..<10 { driver.feed(high, tenth: tenth) }
        XCTAssertTrue(driver.actions.isEmpty)
    }

    func testQuietUnderThreeSecondsDoesNotStop() {
        var driver = makeDriver()
        for tenth in 0...2 { driver.feed(high, tenth: tenth) }
        for tenth in 3...32 { driver.feed(low, tenth: tenth) }
        driver.feed(high, tenth: 33)
        for tenth in 34...60 { driver.feed(low, tenth: tenth) }
        XCTAssertEqual(driver.actions.map(\.action), [.startRecording])
    }

    func testQuietOverThreeSecondsStops() {
        var driver = makeDriver()
        for tenth in 0...2 { driver.feed(high, tenth: tenth) }
        for tenth in 3...40 { driver.feed(low, tenth: tenth) }
        XCTAssertEqual(driver.actions.map(\.action), [.startRecording, .stopRecording])
        let stopTime = driver.actions[1].time
        XCTAssertGreaterThanOrEqual(stopTime, 3.2)
        XCTAssertLessThanOrEqual(stopTime, 3.5)
    }

    func testMaxClipLengthStopsUnderContinuousMotion() {
        var driver = makeDriver()
        for tenth in 0...700 { driver.feed(high, tenth: tenth) }
        let stops = driver.actions.filter { $0.action == .stopRecording }
        XCTAssertEqual(stops.count, 1)
        guard let stopTime = stops.first?.time else { return }
        XCTAssertGreaterThanOrEqual(stopTime, 60.0)
        XCTAssertLessThanOrEqual(stopTime, 60.5)
    }

    func testCooldownBlocksRestartWithinTwoSecondsOfStop() {
        var driver = makeDriver()
        for tenth in 0...2 { driver.feed(high, tenth: tenth) }
        for tenth in 3...40 { driver.feed(low, tenth: tenth) }
        guard let stopTime = driver.actions.first(where: { $0.action == .stopRecording })?.time else {
            XCTFail("Expected a stop")
            return
        }
        for tenth in 41...80 { driver.feed(high, tenth: tenth) }

        let starts = driver.actions.filter { $0.action == .startRecording }.map(\.time)
        XCTAssertEqual(starts.count, 2)
        XCTAssertGreaterThanOrEqual(starts[1] - stopTime, 2.0 - 0.001)
    }

    func testNotRecordingNeverReturnsStop() {
        var trigger = MotionTrigger(config: MotionTriggerConfig(warmup: 0), threshold: MotionSensitivity.medium.threshold)
        for tenth in 0...1000 {
            let score = tenth % 7 < 4 ? high : low
            XCTAssertNotEqual(trigger.process(score: score, at: Double(tenth) / 10, isRecording: false), .stopRecording)
        }
    }
}
