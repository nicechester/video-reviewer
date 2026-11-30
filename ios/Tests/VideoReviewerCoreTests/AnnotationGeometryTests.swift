import XCTest
import CoreGraphics
@testable import VideoReviewerCore

final class AnnotationGeometryTests: XCTestCase {
    private let accuracy: CGFloat = 0.0001

    private func assertPoint(_ actual: CGPoint, _ expected: CGPoint, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
    }

    func testLineHitInsideToleranceAndMissOutside() {
        let line = AnnotationType.line(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0))
        XCTAssertTrue(AnnotationGeometry.hitTest(line, lineWidth: 3, at: CGPoint(x: 50, y: 11)))
        XCTAssertFalse(AnnotationGeometry.hitTest(line, lineWidth: 3, at: CGPoint(x: 50, y: 13)))
    }

    func testZeroLengthLineHitsNearItsPoint() {
        let line = AnnotationType.line(CGPoint(x: 10, y: 10), CGPoint(x: 10, y: 10))
        XCTAssertTrue(AnnotationGeometry.hitTest(line, lineWidth: 3, at: CGPoint(x: 15, y: 10)))
        XCTAssertFalse(AnnotationGeometry.hitTest(line, lineWidth: 3, at: CGPoint(x: 30, y: 10)))
    }

    func testToleranceGrowsWithLineWidth() {
        XCTAssertEqual(AnnotationGeometry.tolerance(lineWidth: 3), 12, accuracy: accuracy)
        XCTAssertEqual(AnnotationGeometry.tolerance(lineWidth: 40), 28, accuracy: accuracy)
    }

    func testCircleOutlineHitButNotCentreOrFarAway() {
        let circle = AnnotationType.circle(center: CGPoint(x: 100, y: 100), radius: 50)
        XCTAssertTrue(AnnotationGeometry.hitTest(circle, lineWidth: 3, at: CGPoint(x: 150, y: 100)))
        XCTAssertFalse(AnnotationGeometry.hitTest(circle, lineWidth: 3, at: CGPoint(x: 100, y: 100)))
        XCTAssertFalse(AnnotationGeometry.hitTest(circle, lineWidth: 3, at: CGPoint(x: 400, y: 400)))
    }

    func testRectangleEdgeHitButNotInterior() {
        let rect = AnnotationType.rectangle(CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertTrue(AnnotationGeometry.hitTest(rect, lineWidth: 3, at: CGPoint(x: 0, y: 50)))
        XCTAssertFalse(AnnotationGeometry.hitTest(rect, lineWidth: 3, at: CGPoint(x: 50, y: 50)))
        XCTAssertFalse(AnnotationGeometry.hitTest(rect, lineWidth: 3, at: CGPoint(x: 300, y: 300)))
    }

    func testSmallRectangleHitsAnywhereNearIt() {
        let rect = AnnotationType.rectangle(CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertTrue(AnnotationGeometry.hitTest(rect, lineWidth: 3, at: CGPoint(x: 5, y: 5)))
        XCTAssertFalse(AnnotationGeometry.hitTest(rect, lineWidth: 3, at: CGPoint(x: 50, y: 50)))
    }

    func testAngleHitOnEitherArmAndAtVertexButNotFarAway() {
        let angle = AnnotationType.angle(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100))
        XCTAssertTrue(AnnotationGeometry.hitTest(angle, lineWidth: 3, at: CGPoint(x: 50, y: 5)))
        XCTAssertTrue(AnnotationGeometry.hitTest(angle, lineWidth: 3, at: CGPoint(x: 105, y: 50)))
        XCTAssertTrue(AnnotationGeometry.hitTest(angle, lineWidth: 3, at: CGPoint(x: 103, y: 2)))
        XCTAssertFalse(AnnotationGeometry.hitTest(angle, lineWidth: 3, at: CGPoint(x: 20, y: 60)))
    }

    func testFreehandSegmentDistance() {
        let stroke = AnnotationType.freehand([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)])
        XCTAssertTrue(AnnotationGeometry.hitTest(stroke, lineWidth: 3, at: CGPoint(x: 50, y: 8)))
        XCTAssertTrue(AnnotationGeometry.hitTest(stroke, lineWidth: 3, at: CGPoint(x: 96, y: 60)))
        XCTAssertFalse(AnnotationGeometry.hitTest(stroke, lineWidth: 3, at: CGPoint(x: 50, y: 20)))
    }

    func testSinglePointFreehandHitsWithinToleranceOfPoint() {
        let dot = AnnotationType.freehand([CGPoint(x: 20, y: 20)])
        XCTAssertTrue(AnnotationGeometry.hitTest(dot, lineWidth: 3, at: CGPoint(x: 25, y: 20)))
        XCTAssertFalse(AnnotationGeometry.hitTest(dot, lineWidth: 3, at: CGPoint(x: 40, y: 20)))
    }

    func testDistanceToSegmentClampsToEndpoints() {
        let a = CGPoint(x: 0, y: 0), b = CGPoint(x: 10, y: 0)
        XCTAssertEqual(AnnotationGeometry.distance(from: CGPoint(x: 5, y: 5), toSegment: a, b), 5, accuracy: accuracy)
        XCTAssertEqual(AnnotationGeometry.distance(from: CGPoint(x: 15, y: 0), toSegment: a, b), 5, accuracy: accuracy)
        XCTAssertEqual(AnnotationGeometry.distance(from: CGPoint(x: 3, y: 4), toSegment: a, a), 5, accuracy: accuracy)
    }

    func testTopmostAnnotationWinsOnOverlap() {
        let bottom = Annotation(type: .line(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)))
        let top = Annotation(type: .line(CGPoint(x: 50, y: -20), CGPoint(x: 50, y: 20)))
        let point = CGPoint(x: 50, y: 0)
        XCTAssertEqual(AnnotationGeometry.hit(in: [bottom, top], at: point), top.id)
        XCTAssertEqual(AnnotationGeometry.hit(in: [top, bottom], at: point), bottom.id)
        XCTAssertNil(AnnotationGeometry.hit(in: [bottom, top], at: CGPoint(x: 500, y: 500)))
    }

    func testTranslatedMovesEveryPointType() {
        let offset = CGSize(width: 10, height: -5)
        XCTAssertEqual(
            AnnotationGeometry.translated(.line(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)), by: offset),
            .line(CGPoint(x: 10, y: -5), CGPoint(x: 110, y: -5))
        )
        XCTAssertEqual(
            AnnotationGeometry.translated(.circle(center: CGPoint(x: 1, y: 1), radius: 4), by: offset),
            .circle(center: CGPoint(x: 11, y: -4), radius: 4)
        )
        XCTAssertEqual(
            AnnotationGeometry.translated(.rectangle(CGRect(x: 0, y: 0, width: 10, height: 20)), by: offset),
            .rectangle(CGRect(x: 10, y: -5, width: 10, height: 20))
        )
        XCTAssertEqual(
            AnnotationGeometry.translated(.freehand([CGPoint(x: 0, y: 0)]), by: offset),
            .freehand([CGPoint(x: 10, y: -5)])
        )
        XCTAssertEqual(
            AnnotationGeometry.translated(.angle(.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1)), by: offset),
            .angle(CGPoint(x: 10, y: -5), CGPoint(x: 11, y: -5), CGPoint(x: 11, y: -4))
        )
    }

    func testScaledKeepsCentroidOfFreehand() {
        let type = AnnotationType.freehand([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 10)])
        let centroid = AnnotationGeometry.centroid(of: type)
        assertPoint(centroid, CGPoint(x: 5, y: 5))

        let scaled = AnnotationGeometry.scaled(type, by: 2, about: centroid)
        assertPoint(AnnotationGeometry.centroid(of: scaled), centroid)
        XCTAssertEqual(AnnotationGeometry.characteristicSize(of: scaled), 20, accuracy: accuracy)
    }

    func testScaledCircleDoublesRadiusAndKeepsCentre() {
        let circle = AnnotationType.circle(center: CGPoint(x: 100, y: 100), radius: 25)
        let centre = AnnotationGeometry.centroid(of: circle)
        let scaled = AnnotationGeometry.scaled(circle, by: 2, about: centre)
        XCTAssertEqual(scaled, .circle(center: CGPoint(x: 100, y: 100), radius: 50))
    }

    func testScaledRectangleKeepsCentre() {
        let rect = AnnotationType.rectangle(CGRect(x: 0, y: 0, width: 40, height: 20))
        let centre = AnnotationGeometry.centroid(of: rect)
        let scaled = AnnotationGeometry.scaled(rect, by: 2, about: centre)
        XCTAssertEqual(scaled, .rectangle(CGRect(x: -20, y: -10, width: 80, height: 40)))
        assertPoint(AnnotationGeometry.centroid(of: scaled), centre)
    }

    func testScaleByOneReturnsSameValue() {
        let line = AnnotationType.line(CGPoint(x: 0.1, y: 0.7), CGPoint(x: 3.3, y: 9.9))
        XCTAssertEqual(AnnotationGeometry.scaled(line, by: 1, about: CGPoint(x: 1.3, y: 2.7)), line)
    }

    func testCharacteristicSizes() {
        XCTAssertEqual(AnnotationGeometry.characteristicSize(of: .line(.zero, CGPoint(x: 30, y: 40))), 40, accuracy: accuracy)
        XCTAssertEqual(AnnotationGeometry.characteristicSize(of: .circle(center: .zero, radius: 15)), 30, accuracy: accuracy)
        XCTAssertEqual(AnnotationGeometry.characteristicSize(of: .rectangle(CGRect(x: 0, y: 0, width: 12, height: 7))), 12, accuracy: accuracy)
    }

    func testZeroSizeShapesDoNotCrashOrProduceNaN() {
        let zeroRect = AnnotationType.rectangle(.zero)
        let zeroCircle = AnnotationType.circle(center: CGPoint(x: 5, y: 5), radius: 0)
        let emptyStroke = AnnotationType.freehand([])

        XCTAssertEqual(AnnotationGeometry.characteristicSize(of: zeroRect), 0)
        XCTAssertEqual(AnnotationGeometry.characteristicSize(of: zeroCircle), 0)
        XCTAssertEqual(AnnotationGeometry.characteristicSize(of: emptyStroke), 0)

        for type in [zeroRect, zeroCircle, emptyStroke] {
            let centre = AnnotationGeometry.centroid(of: type)
            XCTAssertFalse(centre.x.isNaN || centre.y.isNaN)
            let scaled = AnnotationGeometry.scaled(type, by: 3, about: centre)
            XCTAssertFalse(AnnotationGeometry.centroid(of: scaled).x.isNaN)
        }

        XCTAssertTrue(AnnotationGeometry.hitTest(zeroRect, lineWidth: 3, at: CGPoint(x: 3, y: 3)))
        XCTAssertFalse(AnnotationGeometry.hitTest(emptyStroke, lineWidth: 3, at: .zero))
        XCTAssertNil(AnnotationGeometry.hit(in: [], at: .zero))
    }

    func testRotatedLineQuarterTurnAboutMidpointSwapsAxes() {
        let line = AnnotationType.line(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0))
        let rotated = AnnotationGeometry.rotated(line, by: .pi / 2, about: CGPoint(x: 50, y: 0))
        guard case .line(let start, let end) = rotated else { return XCTFail("Expected line") }
        assertPoint(start, CGPoint(x: 50, y: -50))
        assertPoint(end, CGPoint(x: 50, y: 50))
    }

    func testRotatedFreehandQuarterTurnAboutOrigin() {
        let stroke = AnnotationType.freehand([CGPoint(x: 10, y: 0), CGPoint(x: 0, y: 10)])
        let rotated = AnnotationGeometry.rotated(stroke, by: .pi / 2, about: .zero)
        guard case .freehand(let points) = rotated else { return XCTFail("Expected freehand") }
        XCTAssertEqual(points.count, 2)
        assertPoint(points[0], CGPoint(x: 0, y: 10))
        assertPoint(points[1], CGPoint(x: -10, y: 0))
    }

    func testRotatedCircleAboutDistantPivotMovesCentreAndKeepsRadius() {
        let circle = AnnotationType.circle(center: CGPoint(x: 100, y: 100), radius: 20)
        let rotated = AnnotationGeometry.rotated(circle, by: .pi / 2, about: .zero)
        guard case .circle(let center, let radius) = rotated else { return XCTFail("Expected circle") }
        assertPoint(center, CGPoint(x: -100, y: 100))
        XCTAssertEqual(radius, 20, accuracy: accuracy)
    }

    func testRotatedCircleAboutOwnCentreIsUnchanged() {
        let circle = AnnotationType.circle(center: CGPoint(x: 100, y: 100), radius: 20)
        XCTAssertEqual(AnnotationGeometry.rotated(circle, by: 1.3, about: CGPoint(x: 100, y: 100)), circle)
    }

    func testRotatedRectangleBecomesClosedFreehandAboutItsCentre() {
        let rect = CGRect(x: 0, y: 0, width: 40, height: 20)
        let centre = CGPoint(x: 20, y: 10)
        let rotated = AnnotationGeometry.rotated(.rectangle(rect), by: .pi / 2, about: centre)
        guard case .freehand(let points) = rotated else { return XCTFail("Expected freehand") }
        XCTAssertEqual(points.count, 5)
        assertPoint(points[4], points[0])
        let corners = Array(points.dropLast())
        assertPoint(AnnotationGeometry.centroid(of: .freehand(corners)), centre)
    }

    func testRotatedAngleKeepsItsAngleValue() {
        let angle = AnnotationType.angle(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100))
        let rotated = AnnotationGeometry.rotated(angle, by: 37 * .pi / 180, about: CGPoint(x: 30, y: 40))
        guard case .angle(let p1, let p2, let p3) = rotated else { return XCTFail("Expected angle") }
        let motion = MotionEngine()
        XCTAssertEqual(
            motion.calculateAngle(p1: p1, p2: p2, p3: p3),
            motion.calculateAngle(p1: CGPoint(x: 0, y: 0), p2: CGPoint(x: 100, y: 0), p3: CGPoint(x: 100, y: 100)),
            accuracy: accuracy
        )
    }

    func testRotatedByZeroReturnsSameValue() {
        let rect = AnnotationType.rectangle(CGRect(x: 3, y: 4, width: 10, height: 6))
        XCTAssertEqual(AnnotationGeometry.rotated(rect, by: 0, about: CGPoint(x: 1, y: 2)), rect)
        let stroke = AnnotationType.freehand([CGPoint(x: 0.1, y: 0.7), CGPoint(x: 3.3, y: 9.9)])
        XCTAssertEqual(AnnotationGeometry.rotated(stroke, by: 0, about: CGPoint(x: 1.3, y: 2.7)), stroke)
    }

    func testRotatingByThetaThenBackRestoresPoints() {
        let points = [CGPoint(x: 12, y: -3), CGPoint(x: 40, y: 25), CGPoint(x: -7, y: 18)]
        let pivot = CGPoint(x: 9, y: 11)
        let theta: CGFloat = 0.7
        let forward = AnnotationGeometry.rotated(.freehand(points), by: theta, about: pivot)
        let back = AnnotationGeometry.rotated(forward, by: -theta, about: pivot)
        guard case .freehand(let restored) = back else { return XCTFail("Expected freehand") }
        XCTAssertEqual(restored.count, points.count)
        for (actual, expected) in zip(restored, points) {
            assertPoint(actual, expected)
        }
    }
}
