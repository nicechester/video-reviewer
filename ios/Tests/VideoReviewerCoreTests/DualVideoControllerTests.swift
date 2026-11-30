import XCTest
@testable import VideoReviewerCore

final class DualVideoControllerTests: XCTestCase {
    func testEqualRangesKeepRate() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: 10, rightRange: 10, leftRate: 0.5), 0.5, accuracy: 1e-6)
    }

    func testShorterRightSpeedsUp() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: 10, rightRange: 5, leftRate: 1.0), 0.5, accuracy: 1e-6)
    }

    func testLongerRightSlowsDown() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: 10, rightRange: 20, leftRate: 0.25), 0.5, accuracy: 1e-6)
    }

    func testRateScalesWithLeftRate() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: 10, rightRange: 5, leftRate: 0.5), 0.25, accuracy: 1e-6)
    }

    func testClampsToMaximum() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: 1, rightRange: 100, leftRate: 1.0), DualVideoController.maxSyncedRate)
    }

    func testClampsToMinimum() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: 100, rightRange: 1, leftRate: 0.1), DualVideoController.minSyncedRate, accuracy: 1e-6)
    }

    func testZeroLeftRangeFallsBackToLeftRate() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: 0, rightRange: 5, leftRate: 0.5), 0.5)
    }

    func testZeroRightRangeFallsBackToLeftRate() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: 10, rightRange: 0, leftRate: 0.5), 0.5)
    }

    func testNaNRangeFallsBackToLeftRate() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: .nan, rightRange: 5, leftRate: 0.5), 0.5)
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: 10, rightRange: .nan, leftRate: 0.5), 0.5)
    }

    func testNegativeLeftRangeFallsBackToLeftRate() {
        XCTAssertEqual(DualVideoController.syncedRightRate(leftRange: -10, rightRange: 5, leftRate: 0.5), 0.5)
    }

    @MainActor
    func testInitiallyNeitherSideLoading() {
        let controller = DualVideoController()
        XCTAssertFalse(controller.isLoading(.left))
        XCTAssertFalse(controller.isLoading(.right))
    }

    @MainActor
    func testBeginLoadingMarksOnlyThatSide() {
        let controller = DualVideoController()
        XCTAssertTrue(controller.beginLoading(.left))
        XCTAssertTrue(controller.isLoading(.left))
        XCTAssertFalse(controller.isLoading(.right))
    }

    @MainActor
    func testEndLoadingClearsSide() {
        let controller = DualVideoController()
        _ = controller.beginLoading(.right)
        controller.endLoading(.right)
        XCTAssertFalse(controller.isLoading(.right))
    }

    @MainActor
    func testSecondBeginOnSameSideIsRejectedAndOneEndClears() {
        let controller = DualVideoController()
        XCTAssertTrue(controller.beginLoading(.left))
        XCTAssertFalse(controller.beginLoading(.left))
        controller.endLoading(.left)
        XCTAssertFalse(controller.isLoading(.left))
    }

    @MainActor
    func testSidesLoadIndependently() {
        let controller = DualVideoController()
        XCTAssertTrue(controller.beginLoading(.left))
        XCTAssertTrue(controller.beginLoading(.right))
        controller.endLoading(.left)
        XCTAssertFalse(controller.isLoading(.left))
        XCTAssertTrue(controller.isLoading(.right))
    }

    @MainActor
    func testEndLoadingWithoutBeginIsNoOp() {
        let controller = DualVideoController()
        controller.endLoading(.left)
        XCTAssertFalse(controller.isLoading(.left))
        XCTAssertTrue(controller.loadingSides.isEmpty)
    }
}
