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

    func testReplayFiresInReview() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "replay", context: .review, at: 10, precededBySilence: true), .replay)
    }

    func testReplayIgnoredWhenIdleOrRecording() {
        var idle = VoiceCommandMatcher()
        XCTAssertNil(idle.process(transcript: "replay", context: .idle, at: 10, precededBySilence: true))
        var recording = VoiceCommandMatcher()
        XCTAssertNil(recording.process(transcript: "replay", context: .recording, at: 10, precededBySilence: true))
    }

    func testReadyStartsInReview() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "ready", context: .review, at: 10, precededBySilence: true), .start)
    }

    func testOkIgnoredInReview() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertNil(matcher.process(transcript: "ok", context: .review, at: 10, precededBySilence: true))
    }

    func testHyphenatedReplayMatches() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "re-play", context: .review, at: 10, precededBySilence: true), .replay)
    }

    func testReplayWithFollowingSpeechIsNotIsolated() {
        var matcher = VoiceCommandMatcher()
        XCTAssertNil(matcher.process(transcript: "replay the clip", context: .review, at: 10, precededBySilence: false))
    }

    func testReplayCooldownBlocksImmediateReady() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "replay", context: .review, at: 10, precededBySilence: true), .replay)
        XCTAssertNil(matcher.process(transcript: "replay ready", context: .review, at: 11, precededBySilence: true))
    }

    func testReadyFiresAfterReplayCooldown() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "replay", context: .review, at: 10, precededBySilence: true), .replay)
        XCTAssertEqual(matcher.process(transcript: "replay ready", context: .review, at: 10 + VoiceCommandMatcher.cooldown, precededBySilence: true), .start)
    }

    func testBoolWrappersMapToContexts() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "ready", isRecording: false, at: 10, precededBySilence: true), .start)
        var recording = VoiceCommandMatcher()
        recording.noteRecordingStarted(at: 0)
        XCTAssertEqual(recording.process(transcript: "ok", isRecording: true, at: 5, precededBySilence: true), .stop)
    }

    func testIsAllowedTable() {
        XCTAssertTrue(VoiceCommandMatcher.isAllowed(.start, in: .idle))
        XCTAssertTrue(VoiceCommandMatcher.isAllowed(.start, in: .review))
        XCTAssertFalse(VoiceCommandMatcher.isAllowed(.start, in: .recording))
        XCTAssertTrue(VoiceCommandMatcher.isAllowed(.stop, in: .recording))
        XCTAssertFalse(VoiceCommandMatcher.isAllowed(.stop, in: .idle))
        XCTAssertFalse(VoiceCommandMatcher.isAllowed(.stop, in: .review))
        XCTAssertTrue(VoiceCommandMatcher.isAllowed(.replay, in: .review))
        XCTAssertFalse(VoiceCommandMatcher.isAllowed(.replay, in: .idle))
        XCTAssertFalse(VoiceCommandMatcher.isAllowed(.replay, in: .recording))
    }

    func testWordsAfterReplayArePartialsCollected() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.evaluate(transcript: "replay", context: .review, at: 10, precededBySilence: true).command, .replay)
        XCTAssertEqual(matcher.wordsAfterCommand, [])
        XCTAssertNil(matcher.evaluate(transcript: "replay point", context: .review, at: 10.2, precededBySilence: false).command)
        XCTAssertNil(matcher.evaluate(transcript: "replay point ten speed", context: .review, at: 10.4, precededBySilence: false).command)
        XCTAssertEqual(matcher.wordsAfterCommand, ["point", "ten", "speed"])
    }

    func testWordsBeforeReplayAreNotCounted() {
        var matcher = VoiceCommandMatcher()
        XCTAssertNil(matcher.evaluate(transcript: "point ten", context: .review, at: 9, precededBySilence: true).command)
        XCTAssertEqual(matcher.evaluate(transcript: "point ten replay", context: .review, at: 10, precededBySilence: true).command, .replay)
        XCTAssertEqual(matcher.wordsAfterCommand, [])
    }

    func testDecimalPointSurvivesNormalization() {
        var matcher = VoiceCommandMatcher()
        _ = matcher.evaluate(transcript: "replay", context: .review, at: 10, precededBySilence: true)
        _ = matcher.evaluate(transcript: "replay 0.5 speed.", context: .review, at: 10.2, precededBySilence: false)
        XCTAssertEqual(matcher.wordsAfterCommand, ["0.5", "speed"])
        XCTAssertEqual(ReplaySpeedParser.rate(from: matcher.wordsAfterCommand), 0.5)
    }

    func testRevisedCommandWordKeepsSpeedTail() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.evaluate(transcript: "Replay", context: .review, at: 10, precededBySilence: true).command, .replay)
        XCTAssertNil(matcher.evaluate(transcript: "Replay at", context: .review, at: 10.2, precededBySilence: false).command)
        XCTAssertEqual(matcher.wordsAfterCommand, ["at"])
        XCTAssertNil(matcher.evaluate(transcript: "Play at", context: .review, at: 10.4, precededBySilence: false).command)
        XCTAssertEqual(matcher.wordsAfterCommand, ["at"])
        XCTAssertNil(matcher.evaluate(transcript: "Play at half speed", context: .review, at: 10.6, precededBySilence: false).command)
        XCTAssertEqual(matcher.wordsAfterCommand, ["at", "half", "speed"])
        XCTAssertEqual(ReplaySpeedParser.rate(from: matcher.wordsAfterCommand), 0.5)
    }

    func testShorterPartialKeepsLastNonEmptyTail() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.evaluate(transcript: "replay", context: .review, at: 10, precededBySilence: true).command, .replay)
        XCTAssertNil(matcher.evaluate(transcript: "play at half speed", context: .review, at: 10.2, precededBySilence: false).command)
        XCTAssertEqual(matcher.wordsAfterCommand, ["at", "half", "speed"])
        XCTAssertNil(matcher.evaluate(transcript: "play", context: .review, at: 10.4, precededBySilence: false).command)
        XCTAssertEqual(matcher.wordsAfterCommand, ["at", "half", "speed"])
        XCTAssertEqual(ReplaySpeedParser.rate(from: matcher.wordsAfterCommand), 0.5)
    }

    func testNewReplayClearsRetainedTail() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.evaluate(transcript: "replay", context: .review, at: 10, precededBySilence: true).command, .replay)
        _ = matcher.evaluate(transcript: "replay half speed", context: .review, at: 10.2, precededBySilence: false)
        XCTAssertEqual(matcher.wordsAfterCommand, ["half", "speed"])
        matcher.resetTranscript()
        XCTAssertEqual(matcher.evaluate(transcript: "replay", context: .review, at: 20, precededBySilence: true).command, .replay)
        XCTAssertEqual(matcher.wordsAfterCommand, [])
    }

    func testPlayFiresAsReplayInReview() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "play", context: .review, at: 10, precededBySilence: true), .replay)
    }

    func testPlayIgnoredWhenIdleOrRecording() {
        var idle = VoiceCommandMatcher()
        XCTAssertNil(idle.process(transcript: "play", context: .idle, at: 10, precededBySilence: true))
        var recording = VoiceCommandMatcher()
        XCTAssertNil(recording.process(transcript: "play", context: .recording, at: 10, precededBySilence: true))
    }

    func testPlayWithSpeedTailCollectsWordsAndParsesRate() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.evaluate(transcript: "play", context: .review, at: 10, precededBySilence: true).command, .replay)
        XCTAssertNil(matcher.evaluate(transcript: "play at half speed", context: .review, at: 10.2, precededBySilence: false).command)
        XCTAssertEqual(matcher.wordsAfterCommand, ["at", "half", "speed"])
        XCTAssertEqual(ReplaySpeedParser.rate(from: matcher.wordsAfterCommand), 0.5)
    }

    func testPlayFollowedByReadyWithinCooldownIsIgnored() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "play", context: .review, at: 10, precededBySilence: true), .replay)
        XCTAssertNil(matcher.process(transcript: "play ready", context: .review, at: 11, precededBySilence: true))
    }

    func testIsAllowedInIdleWithClip() {
        XCTAssertTrue(VoiceCommandMatcher.isAllowed(.start, in: .idleWithClip))
        XCTAssertTrue(VoiceCommandMatcher.isAllowed(.replay, in: .idleWithClip))
        XCTAssertFalse(VoiceCommandMatcher.isAllowed(.stop, in: .idleWithClip))
        XCTAssertFalse(VoiceCommandMatcher.isAllowed(.replay, in: .idle))
    }

    func testReplayFiresInIdleWithClip() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "replay", context: .idleWithClip, at: 10, precededBySilence: true), .replay)
    }

    func testPlayFiresAsReplayInIdleWithClip() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "play", context: .idleWithClip, at: 10, precededBySilence: true), .replay)
    }

    func testReadyStartsInIdleWithClip() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.process(transcript: "ready", context: .idleWithClip, at: 10, precededBySilence: true), .start)
    }

    func testOkIgnoredInIdleWithClip() {
        var matcher = VoiceCommandMatcher()
        matcher.noteRecordingStarted(at: 0)
        XCTAssertNil(matcher.process(transcript: "ok", context: .idleWithClip, at: 10, precededBySilence: true))
    }

    func testReplayIgnoredWhenIdleWithoutClip() {
        var matcher = VoiceCommandMatcher()
        XCTAssertNil(matcher.process(transcript: "replay", context: .idle, at: 10, precededBySilence: true))
    }

    func testIdleWithClipCollectsSpeedTail() {
        var matcher = VoiceCommandMatcher()
        XCTAssertEqual(matcher.evaluate(transcript: "replay", context: .idleWithClip, at: 10, precededBySilence: true).command, .replay)
        XCTAssertNil(matcher.evaluate(transcript: "replay half speed", context: .idleWithClip, at: 10.2, precededBySilence: false).command)
        XCTAssertEqual(matcher.wordsAfterCommand, ["half", "speed"])
        XCTAssertEqual(ReplaySpeedParser.rate(from: matcher.wordsAfterCommand), 0.5)
    }

    func testReplayQuietPeriodIsShorterThanMaxWait() {
        XCTAssertLessThan(ReplaySpeedParser.quietPeriod, ReplaySpeedParser.maxWait)
    }
}

final class ReplaySpeedParserTests: XCTestCase {
    private func rate(_ phrase: String) -> Float? {
        ReplaySpeedParser.rate(from: phrase.split(separator: " ").map(String.init))
    }

    func testPointTenSpeedIsTenth() {
        XCTAssertEqual(rate("point ten speed"), 0.1)
    }

    func testHalfSpeed() {
        XCTAssertEqual(rate("half speed"), 0.5)
    }

    func testPointFiveIsHalf() {
        XCTAssertEqual(rate("point five"), 0.5)
    }

    func testDecimalDigitsParse() {
        XCTAssertEqual(rate("0.5"), 0.5)
        XCTAssertEqual(rate("1.5"), 1.5)
    }

    func testDoubleIsTwo() {
        XCTAssertEqual(rate("double"), 2.0)
    }

    func testTwoTimesIsTwo() {
        XCTAssertEqual(rate("two times"), 2.0)
    }

    func testTwoXIsTwo() {
        XCTAssertEqual(rate("2x"), 2.0)
        XCTAssertEqual(rate("2 x"), 2.0)
    }

    func testNormalIsOne() {
        XCTAssertEqual(rate("normal"), 1.0)
        XCTAssertEqual(rate("regular"), 1.0)
        XCTAssertEqual(rate("one"), 1.0)
    }

    func testPointTwoFiveIsQuarter() {
        XCTAssertEqual(rate("point two five"), 0.25)
        XCTAssertEqual(rate("point 25"), 0.25)
    }

    func testPointDigitVariants() {
        XCTAssertEqual(rate("point 5"), 0.5)
        XCTAssertEqual(rate("point 10"), 0.1)
        XCTAssertEqual(rate("point one"), 0.1)
        XCTAssertEqual(rate("point10"), 0.1)
        XCTAssertEqual(rate("at point10 speed"), 0.1)
    }

    func testQuarterAndPunctuationAndCase() {
        XCTAssertEqual(rate("Quarter speed."), 0.25)
    }

    func testEmptyIsNil() {
        XCTAssertNil(ReplaySpeedParser.rate(from: []))
    }

    func testOutOfRangeIsNil() {
        XCTAssertNil(rate("ten"))
        XCTAssertNil(rate("5"))
        XCTAssertNil(rate("point zero five"))
    }

    func testUnparseableIsNil() {
        XCTAssertNil(rate("the clip"))
        XCTAssertNil(rate("point"))
    }
}
