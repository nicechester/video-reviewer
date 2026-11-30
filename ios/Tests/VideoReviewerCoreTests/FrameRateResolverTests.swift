import XCTest
@testable import VideoReviewerCore

final class FrameRateResolverTests: XCTestCase {
    func testPreferredSupportedIsReturned() {
        XCTAssertEqual(resolveFrameRate(preferred: .fps60, supported: [.fps30, .fps60, .fps240]), .fps60)
    }

    func testPreferredAboveMaxFallsBackToHighestSupportedBelow() {
        XCTAssertEqual(resolveFrameRate(preferred: .fps240, supported: [.fps30, .fps60, .fps120]), .fps120)
    }

    func testPreferredBelowMinFallsBackToLowestSupported() {
        XCTAssertEqual(resolveFrameRate(preferred: .fps30, supported: [.fps60, .fps120]), .fps60)
    }

    func testEmptySupportedReturnsPreferred() {
        XCTAssertEqual(resolveFrameRate(preferred: .fps120, supported: []), .fps120)
    }
}
