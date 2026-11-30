import XCTest
import CoreGraphics
@testable import VideoReviewerCore

final class AnnotationEngineSelectionTests: XCTestCase {
    private let lineA = Annotation(type: .line(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)))
    private let lineB = Annotation(type: .line(CGPoint(x: 0, y: 200), CGPoint(x: 100, y: 200)))
    private let lineC = Annotation(type: .line(CGPoint(x: 0, y: 400), CGPoint(x: 100, y: 400)))

    private func draw(_ engine: AnnotationEngine, at frameTime: Double = 0) {
        engine.currentTool = .line
        engine.beginStroke(at: .zero)
        engine.continueStroke(to: CGPoint(x: 10, y: 10))
        engine.endStroke(frameTime: frameTime)
    }

    private func ids(_ engine: AnnotationEngine) -> [UUID] {
        engine.annotations.map(\.id)
    }

    private func onLineA() -> CGPoint { CGPoint(x: 50, y: 0) }

    func testTapSelectsTopmostShapeUnderPoint() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA, lineB], trim: nil)
        engine.handleTap(at: onLineA())
        XCTAssertEqual(engine.selectedID, lineA.id)
        XCTAssertEqual(engine.selectedAnnotation, lineA)
    }

    func testTapOnEmptySpaceClearsSelection() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.handleTap(at: onLineA())
        engine.handleTap(at: CGPoint(x: 500, y: 500))
        XCTAssertNil(engine.selectedID)
        XCTAssertNil(engine.selectedAnnotation)
    }

    func testChangingToAnotherToolClearsSelection() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.handleTap(at: onLineA())
        engine.currentTool = .circle
        XCTAssertNil(engine.selectedID)
    }

    func testChangingToEraserKeepsSelection() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.handleTap(at: onLineA())
        engine.currentTool = .eraser
        XCTAssertEqual(engine.selectedID, lineA.id)
    }

    func testEraserOnUnselectedShapeSelectsThenSecondTapErases() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA, lineB], trim: nil)
        engine.currentTool = .eraser

        engine.handleTap(at: onLineA())
        XCTAssertEqual(engine.selectedID, lineA.id)
        XCTAssertEqual(ids(engine), [lineA.id, lineB.id])

        engine.handleTap(at: onLineA())
        XCTAssertEqual(ids(engine), [lineB.id])
        XCTAssertNil(engine.selectedID)
    }

    func testEraserTapOnEmptySpaceClearsSelectionWithoutErasing() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.currentTool = .eraser
        engine.handleTap(at: onLineA())
        engine.handleTap(at: CGPoint(x: 500, y: 500))
        XCTAssertNil(engine.selectedID)
        XCTAssertEqual(ids(engine), [lineA.id])
    }

    func testEraseThenUndoRestoresAtOriginalIndexWithSameID() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA, lineB, lineC], trim: nil)
        engine.select(lineB.id)
        engine.eraseSelected()
        XCTAssertEqual(ids(engine), [lineA.id, lineC.id])

        engine.undo()
        XCTAssertEqual(ids(engine), [lineA.id, lineB.id, lineC.id])
        XCTAssertEqual(engine.annotations[1], lineB)
        XCTAssertNil(engine.selectedID)
    }

    func testMoveThenUndoRestoresBeforeState() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.select(lineA.id)

        engine.beginMove()
        engine.updateMove(translation: CGSize(width: 20, height: 0))
        engine.updateMove(translation: CGSize(width: 30, height: 5))
        engine.endMove()
        XCTAssertEqual(engine.annotations[0].type, .line(CGPoint(x: 30, y: 5), CGPoint(x: 130, y: 5)))

        engine.undo()
        XCTAssertEqual(engine.annotations[0].type, lineA.type)
        XCTAssertEqual(engine.selectedID, lineA.id)
    }

    func testResizeThenUndoRestoresBeforeState() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.select(lineA.id)

        engine.beginResize()
        engine.updateResize(scale: 2)
        engine.updateResize(scale: 3)
        engine.endResize()
        XCTAssertEqual(engine.annotations[0].type, AnnotationGeometry.scaled(lineA.type, by: 3, about: AnnotationGeometry.centroid(of: lineA.type)))

        engine.undo()
        XCTAssertEqual(engine.annotations[0].type, lineA.type)
    }

    func testResizeIsRelativeToSnapshotNotCompounded() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.select(lineA.id)
        engine.beginResize()
        engine.updateResize(scale: 2)
        engine.updateResize(scale: 2)
        engine.endResize()
        let expected = AnnotationGeometry.scaled(lineA.type, by: 2, about: AnnotationGeometry.centroid(of: lineA.type))
        XCTAssertEqual(engine.annotations[0].type, expected)
    }

    func testResizeClampsToMinimumAndMaximumSize() {
        let engine = AnnotationEngine()
        let medium = Annotation(type: .line(CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0)))
        engine.load(annotations: [medium], trim: nil)
        engine.select(medium.id)

        engine.beginResize()
        engine.updateResize(scale: 0.1)
        XCTAssertEqual(AnnotationGeometry.characteristicSize(of: engine.annotations[0].type), 24, accuracy: 0.0001)

        engine.updateResize(scale: 100)
        XCTAssertEqual(AnnotationGeometry.characteristicSize(of: engine.annotations[0].type), 240, accuracy: 0.0001)
        engine.endResize()
    }

    func testResizeDoesNotGrowSmallShapeAtScaleOne() {
        let engine = AnnotationEngine()
        let tiny = Annotation(type: .line(CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)))
        engine.load(annotations: [tiny], trim: nil)
        engine.select(tiny.id)
        engine.beginResize()
        engine.updateResize(scale: 1)
        engine.endResize()
        XCTAssertEqual(engine.annotations[0].type, tiny.type)
    }

    func testResizeOfZeroSizeShapeDoesNotProduceNaN() {
        let engine = AnnotationEngine()
        let dot = Annotation(type: .freehand([CGPoint(x: 5, y: 5)]))
        engine.load(annotations: [dot], trim: nil)
        engine.select(dot.id)
        engine.beginResize()
        engine.updateResize(scale: 3)
        engine.endResize()
        guard case .freehand(let points) = engine.annotations[0].type else {
            return XCTFail("Expected freehand")
        }
        XCTAssertEqual(points, [CGPoint(x: 5, y: 5)])
    }

    func testMixedStackUndoesInReverseOrderAndLeavesTrimAlone() {
        let engine = AnnotationEngine()
        let trim = TrimRange(start: 1, end: 3)

        draw(engine)
        let a = engine.annotations[0]
        engine.setTrim(trim)

        engine.select(a.id)
        engine.beginMove()
        engine.updateMove(translation: CGSize(width: 40, height: 0))
        engine.endMove()
        let moved = engine.annotations[0].type

        engine.beginResize()
        engine.updateResize(scale: 2)
        engine.endResize()
        let resized = engine.annotations[0].type

        engine.eraseSelected()
        XCTAssertTrue(engine.annotations.isEmpty)

        engine.undo()
        XCTAssertEqual(engine.annotations.map(\.id), [a.id])
        XCTAssertEqual(engine.annotations[0].type, resized)
        XCTAssertEqual(engine.trim, trim)

        engine.undo()
        XCTAssertEqual(engine.annotations[0].type, moved)
        XCTAssertEqual(engine.trim, trim)

        engine.undo()
        XCTAssertEqual(engine.annotations[0].type, a.type)
        XCTAssertEqual(engine.trim, trim)

        engine.undo()
        XCTAssertNil(engine.trim)
        XCTAssertEqual(engine.annotations.map(\.id), [a.id])

        engine.undo()
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertFalse(engine.canUndo)
    }

    func testCanUndoAfterErasingOnlyAnnotation() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.select(lineA.id)
        engine.eraseSelected()
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertTrue(engine.canUndo)

        engine.undo()
        XCTAssertEqual(ids(engine), [lineA.id])
    }

    func testZeroDeltaMoveAndScaleOneResizePushNoEntry() {
        let engine = AnnotationEngine()
        draw(engine)
        let a = engine.annotations[0]
        engine.select(a.id)

        engine.beginMove()
        engine.updateMove(translation: .zero)
        engine.endMove()

        engine.beginResize()
        engine.updateResize(scale: 1)
        engine.endResize()

        engine.undo()
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertFalse(engine.canUndo)
    }

    func testRemoveAnnotationDropsTransformEntriesAndClearsSelection() {
        let engine = AnnotationEngine()
        draw(engine)
        draw(engine)
        let first = engine.annotations[0]

        engine.select(first.id)
        engine.beginMove()
        engine.updateMove(translation: CGSize(width: 10, height: 10))
        engine.endMove()

        engine.removeAnnotation(first)
        XCTAssertNil(engine.selectedID)

        engine.undo()
        XCTAssertEqual(ids(engine), [])
        XCTAssertFalse(engine.canUndo)
    }

    func testClearAllDropsTransformAndEraseEntriesAndClearsSelection() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA, lineB], trim: nil)
        engine.select(lineA.id)
        engine.beginMove()
        engine.updateMove(translation: CGSize(width: 10, height: 0))
        engine.endMove()
        engine.select(lineB.id)
        engine.eraseSelected()

        engine.clearAll()
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertNil(engine.selectedID)
        XCTAssertFalse(engine.canUndo)

        engine.undo()
        XCTAssertTrue(engine.annotations.isEmpty)
    }

    func testUndoClearsSelectionWhenSelectedAnnotationIsRemoved() {
        let engine = AnnotationEngine()
        draw(engine)
        engine.select(engine.annotations[0].id)
        engine.undo()
        XCTAssertNil(engine.selectedID)
    }

    func testCancelStrokeCreatesNoAnnotation() {
        let engine = AnnotationEngine()
        engine.currentTool = .line
        engine.beginStroke(at: .zero)
        engine.continueStroke(to: CGPoint(x: 10, y: 10))
        engine.cancelStroke()
        XCTAssertFalse(engine.isStroking)
        XCTAssertNil(engine.inProgressType)
        engine.endStroke(frameTime: 0)
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertFalse(engine.canUndo)
    }

    func testBeginStrokeIsIgnoredForEraser() {
        let engine = AnnotationEngine()
        engine.currentTool = .eraser
        engine.beginStroke(at: .zero)
        XCTAssertFalse(engine.isStroking)
    }

    func testRotateLineThenUndoRestoresBeforeState() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.select(lineA.id)

        engine.beginRotate()
        engine.updateRotate(angle: .pi / 2)
        engine.endRotate()
        XCTAssertNotEqual(engine.annotations[0].type, lineA.type)
        XCTAssertTrue(engine.canUndo)

        engine.undo()
        XCTAssertEqual(engine.annotations[0].type, lineA.type)
    }

    func testRotateRectangleThenUndoRestoresRectangle() {
        let rect = Annotation(type: .rectangle(CGRect(x: 0, y: 0, width: 40, height: 20)))
        let engine = AnnotationEngine()
        engine.load(annotations: [rect], trim: nil)
        engine.select(rect.id)

        engine.beginRotate()
        engine.updateRotate(angle: 0.5)
        engine.endRotate()
        XCTAssertNotEqual(engine.annotations[0].type, rect.type)

        engine.undo()
        XCTAssertEqual(engine.annotations[0].type, .rectangle(CGRect(x: 0, y: 0, width: 40, height: 20)))
    }

    func testZeroRotationPushesNoEntry() {
        let engine = AnnotationEngine()
        draw(engine)
        let a = engine.annotations[0]
        engine.select(a.id)

        engine.beginRotate()
        engine.updateRotate(angle: 0)
        engine.endRotate()
        XCTAssertEqual(engine.annotations[0].type, a.type)

        engine.undo()
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertFalse(engine.canUndo)
    }

    func testRotateWithNothingSelectedChangesNothing() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        let couldUndoBefore = engine.canUndo

        engine.beginRotate()
        engine.updateRotate(angle: 1)
        engine.endRotate()
        XCTAssertEqual(engine.annotations, [lineA])
        XCTAssertEqual(engine.canUndo, couldUndoBefore)
    }

    func testMoveThenRotateThenUndoTwiceRestoresOriginal() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.select(lineA.id)

        engine.beginMove()
        engine.updateMove(translation: CGSize(width: 20, height: 0))
        engine.endMove()
        let moved = engine.annotations[0].type

        engine.beginRotate()
        engine.updateRotate(angle: .pi / 2)
        engine.endRotate()
        XCTAssertNotEqual(engine.annotations[0].type, moved)

        engine.undo()
        XCTAssertEqual(engine.annotations[0].type, moved)
        engine.undo()
        XCTAssertEqual(engine.annotations[0].type, lineA.type)
    }

    func testRepeatedRotateUpdatesDoNotAccumulate() {
        let stepped = AnnotationEngine()
        stepped.load(annotations: [lineA], trim: nil)
        stepped.select(lineA.id)
        stepped.beginRotate()
        stepped.updateRotate(angle: 0.5)
        stepped.updateRotate(angle: 1.0)
        stepped.endRotate()

        let direct = AnnotationEngine()
        direct.load(annotations: [lineA], trim: nil)
        direct.select(lineA.id)
        direct.beginRotate()
        direct.updateRotate(angle: 1.0)
        direct.endRotate()

        XCTAssertEqual(stepped.annotations[0].type, direct.annotations[0].type)
    }

    func testCombinedPinchAndRotateShareOneUndoEntry() {
        let engine = AnnotationEngine()
        engine.load(annotations: [lineA], trim: nil)
        engine.select(lineA.id)

        engine.beginResize()
        engine.beginRotate()
        engine.updateResize(scale: 2)
        engine.updateRotate(angle: .pi / 4)
        engine.endResize()
        engine.endRotate()

        let center = AnnotationGeometry.centroid(of: lineA.type)
        let expected = AnnotationGeometry.rotated(
            AnnotationGeometry.scaled(lineA.type, by: 2, about: center),
            by: .pi / 4,
            about: center
        )
        XCTAssertEqual(engine.annotations[0].type, expected)

        engine.undo()
        XCTAssertEqual(engine.annotations[0].type, lineA.type)
        engine.undo()
        XCTAssertTrue(engine.annotations.isEmpty)
    }
}
