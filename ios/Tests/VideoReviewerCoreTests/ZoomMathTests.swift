import XCTest
import CoreGraphics
@testable import VideoReviewerCore

final class ZoomMathTests: XCTestCase {
    func testInRangeUnchanged() {
        XCTAssertEqual(clampZoomFactor(2, min: 1, max: 10), 2)
    }

    func testBelowMinClampsToMin() {
        XCTAssertEqual(clampZoomFactor(0.5, min: 1, max: 10), 1)
    }

    func testAboveMaxClampsToMax() {
        XCTAssertEqual(clampZoomFactor(15, min: 1, max: 10), 10)
    }

    func testNaNReturnsMin() {
        XCTAssertEqual(clampZoomFactor(.nan, min: 1, max: 10), 1)
    }

    func testInfinityReturnsMin() {
        XCTAssertEqual(clampZoomFactor(.infinity, min: 1, max: 10), 1)
        XCTAssertEqual(clampZoomFactor(-.infinity, min: 1, max: 10), 1)
    }

    func testMaxBelowMinReturnsMin() {
        XCTAssertEqual(clampZoomFactor(5, min: 3, max: 1), 3)
    }

    func testZoomFactorAppliesPinchScale() {
        XCTAssertEqual(zoomFactor(base: 2, pinchScale: 1.5, min: 1, max: 10), 3)
    }

    func testZoomFactorClampsToMax() {
        XCTAssertEqual(zoomFactor(base: 8, pinchScale: 2, min: 1, max: 10), 10)
    }

    func testZoomFactorClampsToMin() {
        XCTAssertEqual(zoomFactor(base: 2, pinchScale: 0.1, min: 1, max: 10), 1)
    }

    func testZoomFactorZeroScaleKeepsBase() {
        XCTAssertEqual(zoomFactor(base: 2, pinchScale: 0, min: 1, max: 10), 2)
    }

    func testZoomFactorNegativeScaleKeepsBase() {
        XCTAssertEqual(zoomFactor(base: 2, pinchScale: -1, min: 1, max: 10), 2)
    }

    func testZoomFactorNaNScaleKeepsBase() {
        XCTAssertEqual(zoomFactor(base: 2, pinchScale: .nan, min: 1, max: 10), 2)
    }
}
