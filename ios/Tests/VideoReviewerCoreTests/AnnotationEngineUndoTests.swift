import XCTest
import CoreGraphics
@testable import VideoReviewerCore

final class AnnotationEngineUndoTests: XCTestCase {
    private func draw(_ engine: AnnotationEngine, at frameTime: Double) {
        engine.currentTool = .line
        engine.beginStroke(at: .zero)
        engine.continueStroke(to: CGPoint(x: 10, y: 10))
        engine.endStroke(frameTime: frameTime)
    }

    private func ids(_ engine: AnnotationEngine) -> [UUID] {
        engine.annotations.map(\.id)
    }

    func testUndoInterleavedAnnotationAndTrimChanges() {
        let engine = AnnotationEngine()
        let t1 = TrimRange(start: 1, end: 3)
        let t2 = TrimRange(start: 1, end: 4)

        draw(engine, at: 0)
        let a = engine.annotations[0].id
        engine.setTrim(t1)
        draw(engine, at: 0.5)
        let b = engine.annotations[1].id
        engine.setTrim(t2)

        engine.undo()
        XCTAssertEqual(engine.trim, t1)
        XCTAssertEqual(ids(engine), [a, b])

        engine.undo()
        XCTAssertEqual(ids(engine), [a])
        XCTAssertEqual(engine.trim, t1)

        engine.undo()
        XCTAssertNil(engine.trim)
        XCTAssertEqual(ids(engine), [a])

        engine.undo()
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertFalse(engine.canUndo)
    }

    func testSettingEqualTrimIsNoOp() {
        let engine = AnnotationEngine()
        let t = TrimRange(start: 1, end: 3)
        engine.setTrim(t)
        engine.setTrim(t)
        engine.undo()
        XCTAssertNil(engine.trim)
        XCTAssertFalse(engine.canUndo)
    }

    func testClearTrimIsUndoable() {
        let engine = AnnotationEngine()
        let t = TrimRange(start: 1, end: 3)
        engine.setTrim(t)
        engine.clearTrim()
        XCTAssertNil(engine.trim)
        engine.undo()
        XCTAssertEqual(engine.trim, t)
    }

    func testClearAllLeavesTrimUntouched() {
        let engine = AnnotationEngine()
        let t = TrimRange(start: 1, end: 3)
        engine.setTrim(t)
        draw(engine, at: 0)
        engine.clearAll()
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertEqual(engine.trim, t)
        XCTAssertTrue(engine.canUndo)

        engine.undo()
        XCTAssertNil(engine.trim)
        XCTAssertFalse(engine.canUndo)
    }

    func testRemoveAnnotationDropsItsUndoEntry() {
        let engine = AnnotationEngine()
        draw(engine, at: 0)
        draw(engine, at: 0)
        let first = engine.annotations[0]
        engine.removeAnnotation(first)

        engine.undo()
        XCTAssertEqual(ids(engine), [])
        XCTAssertFalse(engine.canUndo)
    }

    func testLoadedAnnotationsUndoNewestFirst() {
        let engine = AnnotationEngine()
        let a1 = Annotation(type: .line(.zero, .zero))
        let a2 = Annotation(type: .line(.zero, .zero))
        engine.load(annotations: [a1, a2], trim: nil)
        XCTAssertTrue(engine.canUndo)

        engine.undo()
        XCTAssertEqual(ids(engine), [a1.id])
        engine.undo()
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertFalse(engine.canUndo)
    }

    func testFallbackRemovesLastAnnotationWhenStackIsEmpty() {
        let engine = AnnotationEngine()
        let a1 = Annotation(type: .line(.zero, .zero))
        let a2 = Annotation(type: .line(.zero, .zero))
        engine.annotations = [a1, a2]
        engine.undo()
        XCTAssertEqual(ids(engine), [a1.id])
    }

    func testLoadSetsTrimWithoutUndoEntry() {
        let engine = AnnotationEngine()
        let t = TrimRange(start: 2, end: nil)
        engine.load(annotations: [], trim: t)
        XCTAssertEqual(engine.trim, t)
        XCTAssertFalse(engine.canUndo)

        engine.undo()
        XCTAssertEqual(engine.trim, t)
    }

    func testUndoOfLoadedAnnotationKeepsLoadedTrim() {
        let engine = AnnotationEngine()
        let t = TrimRange(start: 2, end: 4)
        engine.load(annotations: [Annotation(type: .line(.zero, .zero))], trim: t)
        engine.undo()
        XCTAssertTrue(engine.annotations.isEmpty)
        XCTAssertEqual(engine.trim, t)
    }
}
