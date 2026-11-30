import XCTest
@testable import VideoReviewerCore

final class VideoSessionTrimTests: XCTestCase {
    func testDecodesOldSessionJSONWithoutTrimKey() throws {
        let json = """
        {
          "id": "6F1D2C3B-4A5B-4C6D-8E7F-9A0B1C2D3E4F",
          "name": "Old session",
          "sport": "Tennis",
          "createdAt": 0,
          "videoFileName": "clip.mov",
          "annotations": [],
          "lastPlaybackTime": 1.5,
          "lastPlaybackRate": 0.5
        }
        """
        let session = try JSONDecoder().decode(VideoSession.self, from: Data(json.utf8))
        XCTAssertNil(session.trim)
        XCTAssertEqual(session.lastPlaybackTime, 1.5)
        XCTAssertEqual(session.videoFileName, "clip.mov")
    }

    func testTrimRoundTripsThroughJSON() throws {
        var session = VideoSession(name: "New", sport: "Golf", videoFileName: "clip.mov")
        session.trim = TrimRange(start: 0.5, end: nil)
        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(VideoSession.self, from: data)
        XCTAssertEqual(decoded.trim, TrimRange(start: 0.5, end: nil))
    }
}
