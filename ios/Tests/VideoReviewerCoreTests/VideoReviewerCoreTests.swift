import XCTest
@testable import VideoReviewerCore

@MainActor
final class DualVideoControllerUnloadTests: XCTestCase {
    func testUnloadLeftResetsPlayerAndMirror() {
        let controller = DualVideoController()
        controller.leftMirrored = true
        controller.unloadLeft()
        XCTAssertEqual(controller.leftPlayer.duration, .zero)
        XCTAssertEqual(controller.leftPlayer.currentTime, .zero)
        XCTAssertFalse(controller.leftPlayer.isPlaying)
        XCTAssertNil(controller.leftPlayer.player.currentItem)
        XCTAssertFalse(controller.leftMirrored)
    }

    func testUnloadRightResetsMirror() {
        let controller = DualVideoController()
        controller.rightMirrored = true
        controller.unloadRight()
        XCTAssertFalse(controller.rightMirrored)
        XCTAssertNil(controller.rightPlayer.player.currentItem)
    }

    func testPrimaryPlayerFallsBackToRightWhenLeftEmpty() {
        let controller = DualVideoController()
        XCTAssertTrue(controller.primaryPlayer === controller.rightPlayer)
    }
}

@MainActor
final class DualVideoControllerSelectionTests: XCTestCase {
    func testDefaultSelectedSideIsLeft() {
        let controller = DualVideoController()
        XCTAssertEqual(controller.selectedSide, .left)
    }

    func testPrimaryPlayerFollowsSelectedSideWhenBothEmpty() {
        let controller = DualVideoController()
        controller.isSynced = false
        controller.selectedSide = .right
        XCTAssertTrue(controller.primaryPlayer === controller.rightPlayer)
        controller.selectedSide = .left
        XCTAssertTrue(controller.primaryPlayer === controller.leftPlayer)
    }
}
