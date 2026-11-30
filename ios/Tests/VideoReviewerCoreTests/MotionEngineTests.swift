import XCTest
@testable import VideoReviewerCore

final class MotionEngineTests: XCTestCase {
    func testAngleCalculation() {
        let engine = MotionEngine()
        // Right angle triangle points
        let p1 = CGPoint(x: 0, y: 100)
        let p2 = CGPoint(x: 0, y: 0)
        let p3 = CGPoint(x: 100, y: 0)
        
        let angle = engine.calculateAngle(p1: p1, p2: p2, p3: p3)
        XCTAssertEqual(angle, 90.0, accuracy: 0.001)
    }
}
