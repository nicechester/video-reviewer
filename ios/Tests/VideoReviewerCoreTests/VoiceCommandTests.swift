import XCTest
@testable import VideoReviewerCore

final class VoiceCommandTests: XCTestCase {
    func testReadyStartsWhenIdle() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10, precededBySilence: true), .start)
    }

    func testReadyIgnoredWhileRecording() {
        var matcher = VoiceCommandMatcher()
        XCTAssertNil(matcher.process(transcript: "ready", isRecording: true, at: 10, precededBySilence: true))
    }

    func testOkStopsWhileRecording() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertEqual(matcher.process(transcript: "ok", isRecording: true, at: 5, precededBySilence: true), .stop)
    }

    func testOkayStopsWhileRecording() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertEqual(matcher.process(transcript: "Okay.", isRecording: true, at: 5, precededBySilence: true), .stop)
    }

    func testOkIgnoredWhenIdle() {
        var matcher = VoiceCommandMatcher()
        XCTAssertNil(matcher.process(transcript: "ok", isRecording: false, at: 10, precededBySilence: true))
    }

    func testPartialMatchesNeverFire() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertNil(matcher.process(transcript: "already", isRecording: false, at: 10, precededBySilence: true))
        XCTAssertNil(matcher.process(transcript: "okayama", isRecording: true, at: 20, precededBySilence: true))
        XCTAssertNil(matcher.process(transcript: "lookout", isRecording: true, at: 30, precededBySilence: true))
    }

    func testOkWithFollowingSpeechIsNotIsolated() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertNil(matcher.process(transcript: "ok so now watch this", isRecording: true, at: 5, precededBySilence: false))
    }

    func testLoneOkAfterGapStops() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertNil(matcher.process(transcript: "we will go", isRecording: true, at: 4, precededBySilence: false))
        XCTAssertEqual(matcher.process(transcript: "we will go ok", isRecording: true, at: 5, precededBySilence: true), .stop)
    }

    func testIsolationGapConstantIsPointSixSeconds() {
        XCTAssertEqual(VoiceCommandMatcher.isolationGap, 0.6)
    }

    func testPartialGrowthFiresOnce() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10, precededBySilence: true), .start)
        XCTAssertNil(matcher.process(transcript: "ready ready", isRecording: false, at: 10.2, precededBySilence: false))
        XCTAssertNil(matcher.process(transcript: "ready ready go", isRecording: false, at: 10.4, precededBySilence: false))
    }

    func testCooldownIgnoresSecondCommandWithinWindow() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10, precededBySilence: true), .start)
        XCTAssertNil(matcher.process(transcript: "ready ok", isRecording: true, at: 11, precededBySilence: true))
    }

    func testCommandFiresAfterCooldown() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10, precededBySilence: true), .start)
        XCTAssertEqual(matcher.process(transcript: "ready ok", isRecording: true, at: 10 + VoiceCommandMatcher.cooldown, precededBySilence: true), .stop)
    }

    func testOkWithinMinimumRecordingAgeIsIgnored() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertNil(matcher.process(transcript: "ok", isRecording: true, at: 0.5, precededBySilence: true))
    }

    func testOkAfterMinimumRecordingAgeFires() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertEqual(matcher.process(transcript: "ok", isRecording: true, at: VoiceCommandMatcher.minimumRecordingAge, precededBySilence: true), .stop)
    }

    func testResetClearsConsumedIndex() {
        var matcher = VoiceCommandMatcher()
        XCTAssertNil(matcher.process(transcript: "ready", isRecording: true, at: 10, precededBySilence: true))
        matcher.reset()
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 20, precededBySilence: true), .start)
    }

    func testResetClearsCooldown() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10, precededBySilence: true), .start)
        matcher.reset()
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10.1, precededBySilence: true), .start)
    }

    func testOkAfterTranscriptRewrittenToSameLengthIsEvaluated() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10, precededBySilence: true), .start)
        matcher.noteRecordingStarted(at: 10)
        XCTAssertEqual(matcher.process(transcript: "ok", isRecording: true, at: 12, precededBySilence: true), .stop)
    }

    func testShrunkTranscriptDoesNotRefireOldCommands() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10, precededBySilence: true), .start)
        XCTAssertEqual(matcher.process(transcript: "ready ok", isRecording: true, at: 12, precededBySilence: true), .stop)
        XCTAssertNil(matcher.process(transcript: "ready", isRecording: false, at: 20, precededBySilence: true))
    }

    func testResetTranscriptKeepsCooldown() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10, precededBySilence: true), .start)
        matcher.resetTranscript()
        XCTAssertNil(matcher.process(transcript: "ready", isRecording: false, at: 10.1, precededBySilence: true))
    }
}
