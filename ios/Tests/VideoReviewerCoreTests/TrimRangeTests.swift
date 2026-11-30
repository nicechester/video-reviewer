import XCTest
@testable import VideoReviewerCore

final class TrimRangeTests: XCTestCase {
    private let frame = 1.0 / 30.0

    func testEmptyTrimNormalizesToNil() {
        XCTAssertNil(TrimRange().normalized)
        XCTAssertNotNil(TrimRange(start: 0).normalized)
        XCTAssertNotNil(TrimRange(end: 2).normalized)
    }

    func testNilBoundsSpanWholeClip() {
        let range = TrimRange()
        XCTAssertEqual(range.lowerBound(duration: 5), 0)
        XCTAssertEqual(range.lastFrameTime(duration: 5), 5)
        XCTAssertEqual(range.endBoundary(duration: 5, frameDuration: frame), 5)
        XCTAssertEqual(range.progress(of: 2.5, duration: 10), 0.25, accuracy: 1e-9)
        XCTAssertEqual(range.time(forProgress: 0.25, duration: 10), 2.5, accuracy: 1e-9)
    }

    func testClampKeepsTimeInsideMarkers() {
        let range = TrimRange(start: 1, end: 3)
        XCTAssertEqual(range.clamp(0.2, duration: 5), 1)
        XCTAssertEqual(range.clamp(2, duration: 5), 2)
        XCTAssertEqual(range.clamp(4, duration: 5), 3)
    }

    func testEndMarkerIsInclusiveSoBoundaryIsOneFramePastIt() {
        let range = TrimRange(start: nil, end: 3)
        XCTAssertEqual(range.lastFrameTime(duration: 5), 3, accuracy: 1e-9)
        XCTAssertEqual(range.endBoundary(duration: 5, frameDuration: frame), 3 + frame, accuracy: 1e-9)
    }

    func testEndBoundaryIsCappedAtDuration() {
        let range = TrimRange(start: nil, end: 4.99)
        XCTAssertEqual(range.endBoundary(duration: 5, frameDuration: 0.1), 5, accuracy: 1e-9)
    }

    func testEndMarkerPastDurationIsCappedAtDuration() {
        let range = TrimRange(start: nil, end: 9)
        XCTAssertEqual(range.lastFrameTime(duration: 5), 5)
        XCTAssertEqual(range.endBoundary(duration: 5, frameDuration: frame), 5)
    }

    func testMarkerAtLastFrame() {
        let last = 5 - frame
        let range = TrimRange(start: last, end: last)
        XCTAssertEqual(range.lowerBound(duration: 5), last, accuracy: 1e-9)
        XCTAssertEqual(range.lastFrameTime(duration: 5), last, accuracy: 1e-9)
        XCTAssertEqual(range.endBoundary(duration: 5, frameDuration: frame), 5, accuracy: 1e-9)
    }

    func testStartAfterEndCollapsesToSingleFrame() {
        let range = TrimRange(start: 3, end: 1)
        XCTAssertEqual(range.lastFrameTime(duration: 5), 3)
        XCTAssertEqual(range.progress(of: 2, duration: 5), 0)
    }

    func testProgressMapsOverTrimmedSpan() {
        let range = TrimRange(start: 1, end: 3)
        XCTAssertEqual(range.progress(of: 1, duration: 5), 0, accuracy: 1e-9)
        XCTAssertEqual(range.progress(of: 2, duration: 5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(range.progress(of: 3, duration: 5), 1, accuracy: 1e-9)
        XCTAssertEqual(range.progress(of: 0.5, duration: 5), 0, accuracy: 1e-9)
        XCTAssertEqual(range.progress(of: 4, duration: 5), 1, accuracy: 1e-9)
    }

    func testTimeForProgressRoundTripsThroughTrimmedSpan() {
        let range = TrimRange(start: 1, end: 3)
        XCTAssertEqual(range.time(forProgress: 0, duration: 5), 1, accuracy: 1e-9)
        XCTAssertEqual(range.time(forProgress: 0.5, duration: 5), 2, accuracy: 1e-9)
        XCTAssertEqual(range.time(forProgress: 1, duration: 5), 3, accuracy: 1e-9)
        XCTAssertEqual(range.time(forProgress: 1.5, duration: 5), 3, accuracy: 1e-9)
        XCTAssertEqual(range.progress(of: range.time(forProgress: 0.3, duration: 5), duration: 5), 0.3, accuracy: 1e-9)
    }

    func testSingleFrameRangeHasZeroProgressSpan() {
        let range = TrimRange(start: 2, end: 2)
        XCTAssertEqual(range.progress(of: 2, duration: 5), 0)
        XCTAssertEqual(range.time(forProgress: 1, duration: 5), 2, accuracy: 1e-9)
    }

    func testSnapRoundsToNearestFrame() {
        XCTAssertEqual(TrimRange.snap(1.02, frameDuration: frame), 31 * frame, accuracy: 1e-9)
        XCTAssertEqual(TrimRange.snap(1.0, frameDuration: frame), 30 * frame, accuracy: 1e-9)
        XCTAssertEqual(TrimRange.snap(0, frameDuration: frame), 0, accuracy: 1e-9)
    }
}
