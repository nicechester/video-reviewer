import Foundation
import CoreGraphics

public enum AnnotationType: Codable, Equatable, Hashable {
    case freehand([CGPoint])
    case line(CGPoint, CGPoint)
    case circle(center: CGPoint, radius: CGFloat)
    case rectangle(CGRect)
    case angle(CGPoint, CGPoint, CGPoint)
}

public struct Annotation: Identifiable, Codable, Equatable, Hashable {
    public let id: UUID
    public var type: AnnotationType
    public var color: AnnotationColor
    public var lineWidth: CGFloat
    public var frameTime: Double
    
    public init(type: AnnotationType, color: AnnotationColor = .red, lineWidth: CGFloat = 3, frameTime: Double = 0) {
        self.id = UUID()
        self.type = type
        self.color = color
        self.lineWidth = lineWidth
        self.frameTime = frameTime
    }
}

public enum AnnotationColor: String, Codable, CaseIterable, Hashable {
    case red, yellow, green, blue, white
    
    public var cgColor: CGColor {
        switch self {
        case .red: return CGColor(red: 1, green: 0.2, blue: 0.2, alpha: 1)
        case .yellow: return CGColor(red: 1, green: 0.9, blue: 0, alpha: 1)
        case .green: return CGColor(red: 0.2, green: 0.9, blue: 0.3, alpha: 1)
        case .blue: return CGColor(red: 0.2, green: 0.5, blue: 1, alpha: 1)
        case .white: return CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        }
    }
}

public enum DrawingTool: String, CaseIterable {
    case pointer, freehand, line, circle, rectangle, angle, eraser
}

public final class AnnotationEngine: ObservableObject {
    @Published public var annotations: [Annotation] = []
    @Published public var currentTool: DrawingTool = .pointer {
        didSet {
            let keepsSelection = currentTool == .pointer || currentTool == .eraser
            if currentTool != oldValue && !keepsSelection { clearSelection() }
        }
    }
    @Published public var currentColor: AnnotationColor = .red
    @Published public var lineWidth: CGFloat = 3
    @Published public private(set) var trim: TrimRange?
    @Published public private(set) var canUndo = false
    @Published public private(set) var selectedID: UUID?

    // Published so the overlay re-renders while the user is dragging.
    @Published private var currentPoints: [CGPoint] = []
    public private(set) var isStroking = false
    private let motionEngine = MotionEngine()

    private var moveSnapshot: (id: UUID, original: AnnotationType)?
    private var transformBase: (id: UUID, original: AnnotationType)?
    private var resizeFactor: CGFloat = 1
    private var rotateAngle: CGFloat = 0
    private var isResizeActive = false
    private var isRotateActive = false
    private static let minimumResizeSize: CGFloat = 24
    private static let maximumResizeScale: CGFloat = 8

    private enum UndoEntry {
        case annotation(UUID)
        case trim(previous: TrimRange?)
        case transform(id: UUID, before: AnnotationType, after: AnnotationType)
        case erase(annotation: Annotation, index: Int)

        var annotationID: UUID? {
            switch self {
            case .annotation(let id): return id
            case .transform(let id, _, _): return id
            case .erase(let annotation, _): return annotation.id
            case .trim: return nil
            }
        }

        var isTrim: Bool {
            if case .trim = self { return true }
            return false
        }

        var isAnnotationEdit: Bool {
            switch self {
            case .transform, .erase: return true
            case .annotation, .trim: return false
            }
        }
    }
    private var undoStack: [UndoEntry] = []

    public init() {}

    public var selectedAnnotation: Annotation? {
        annotations.first { $0.id == selectedID }
    }

    /// How many points one unit of annotation coordinates is. Annotations are stored as fractions of the
    /// video's displayed width, so the overlay sets this to that width in points. Left at 1, coordinates are points.
    public var pointsPerUnit: CGFloat = 1

    public func select(_ id: UUID?) {
        selectedID = id
    }

    public func clearSelection() {
        selectedID = nil
    }

    public func beginStroke(at point: CGPoint) {
        guard currentTool != .eraser, currentTool != .pointer else { return }
        currentPoints = [point]
        isStroking = true
    }

    public func cancelStroke() {
        currentPoints = []
        isStroking = false
    }

    public func continueStroke(to point: CGPoint) {
        guard isStroking else { return }
        currentPoints.append(point)
    }

    public func endStroke(frameTime: Double) {
        defer {
            currentPoints = []
            isStroking = false
        }
        guard let type = Self.shape(for: currentTool, points: currentPoints) else { return }
        let annotation = Annotation(type: type, color: currentColor, lineWidth: lineWidth, frameTime: frameTime)
        annotations.append(annotation)
        undoStack.append(.annotation(annotation.id))
        updateCanUndo()
    }

    public func setTrim(_ newTrim: TrimRange?) {
        let normalized = newTrim?.normalized
        guard normalized != trim else { return }
        undoStack.append(.trim(previous: trim))
        trim = normalized
        updateCanUndo()
    }

    public func clearTrim() { setTrim(nil) }

    /// Used when opening a saved session. Loaded annotations are undoable; the trim is not.
    public func load(annotations newAnnotations: [Annotation], trim newTrim: TrimRange?) {
        annotations = newAnnotations
        trim = newTrim?.normalized
        undoStack = newAnnotations.map { .annotation($0.id) }
        clearSelection()
        updateCanUndo()
    }

    /// Selects the topmost shape under the point, or clears the selection on empty space.
    /// With the eraser, tapping the already-selected shape erases it.
    public func handleTap(at point: CGPoint) {
        guard let hit = AnnotationGeometry.hit(in: annotations, at: point, pointsPerUnit: pointsPerUnit) else {
            clearSelection()
            return
        }
        if hit == selectedID && currentTool == .eraser {
            eraseSelected()
        } else {
            select(hit)
        }
    }

    public func eraseSelected() {
        guard let id = selectedID, let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        let removed = annotations.remove(at: index)
        undoStack.append(.erase(annotation: removed, index: index))
        clearSelection()
        updateCanUndo()
    }

    /// Starts moving the selected shape. Call `updateMove` during the drag and `endMove` when it ends.
    public func beginMove() {
        guard let annotation = selectedAnnotation else { return }
        moveSnapshot = (annotation.id, annotation.type)
    }

    /// Moves the shape from its state at `beginMove`, so repeated calls do not accumulate.
    public func updateMove(translation: CGSize) {
        guard let snapshot = moveSnapshot, let index = annotations.firstIndex(where: { $0.id == snapshot.id }) else { return }
        annotations[index].type = AnnotationGeometry.translated(snapshot.original, by: translation)
    }

    public func endMove() {
        pushTransform(moveSnapshot)
        moveSnapshot = nil
    }

    /// Starts resizing the selected shape. Call `updateResize` during the pinch and `endResize` when it ends.
    public func beginResize() {
        guard selectedAnnotation != nil else { return }
        isResizeActive = true
        beginTransformSession()
    }

    /// Scales the shape from its state at `beginResize`, so repeated calls do not compound.
    /// The scale is clamped so shrinking stops at 24 pt (or the original size, if smaller) and growth stops at 8x.
    public func updateResize(scale: CGFloat) {
        guard isResizeActive, let base = transformBase else { return }
        let size = AnnotationGeometry.characteristicSize(of: base.original)
        let minimumSize = Self.minimumResizeSize / max(pointsPerUnit, .ulpOfOne)
        var factor = scale
        if size > 0 {
            factor = max(factor, min(1, minimumSize / size))
        }
        factor = min(factor, Self.maximumResizeScale)
        resizeFactor = factor
        applyTransform()
    }

    public func endResize() {
        isResizeActive = false
        endTransformSessionIfIdle()
    }

    /// Starts rotating the selected shape. Call `updateRotate` during the twist and `endRotate` when it ends.
    public func beginRotate() {
        guard selectedAnnotation != nil else { return }
        isRotateActive = true
        beginTransformSession()
    }

    /// Rotates the shape about its centroid by `angle` radians (clockwise positive), measured from its state at
    /// `beginRotate`, so repeated calls do not accumulate.
    public func updateRotate(angle: CGFloat) {
        guard isRotateActive, transformBase != nil else { return }
        rotateAngle = angle
        applyTransform()
    }

    public func endRotate() {
        isRotateActive = false
        endTransformSessionIfIdle()
    }

    /// Records the selected shape as the base of a pinch or twist. Pinch and twist in one gesture share it.
    private func beginTransformSession() {
        guard transformBase == nil, let annotation = selectedAnnotation else { return }
        transformBase = (annotation.id, annotation.type)
        resizeFactor = 1
        rotateAngle = 0
    }

    /// Sets the shape to the base scaled by `resizeFactor` and then rotated by `rotateAngle`, both about the base centroid.
    private func applyTransform() {
        guard let base = transformBase, let index = annotations.firstIndex(where: { $0.id == base.id }) else { return }
        let center = AnnotationGeometry.centroid(of: base.original)
        annotations[index].type = AnnotationGeometry.rotated(
            AnnotationGeometry.scaled(base.original, by: resizeFactor, about: center),
            by: rotateAngle,
            about: center
        )
    }

    /// Pushes one undo entry once neither pinch nor twist is still active.
    private func endTransformSessionIfIdle() {
        guard !isResizeActive, !isRotateActive else { return }
        pushTransform(transformBase)
        transformBase = nil
        resizeFactor = 1
        rotateAngle = 0
    }

    private func pushTransform(_ snapshot: (id: UUID, original: AnnotationType)?) {
        guard let snapshot, let index = annotations.firstIndex(where: { $0.id == snapshot.id }) else { return }
        let after = annotations[index].type
        guard after != snapshot.original else { return }
        undoStack.append(.transform(id: snapshot.id, before: snapshot.original, after: after))
        updateCanUndo()
    }

    /// The shape currently being drawn, for live preview. Nil when nothing is drawable yet.
    public var inProgressType: AnnotationType? {
        Self.shape(for: currentTool, points: currentPoints)
    }

    /// Builds the shape a tool produces from a set of gesture points.
    static func shape(for tool: DrawingTool, points: [CGPoint]) -> AnnotationType? {
        switch tool {
        case .freehand:
            return points.count > 1 ? .freehand(points) : nil
        case .line:
            guard let first = points.first, let last = points.last, points.count >= 2 else { return nil }
            return .line(first, last)
        case .circle:
            guard let center = points.first, let edge = points.last, points.count >= 2 else { return nil }
            return .circle(center: center, radius: hypot(edge.x - center.x, edge.y - center.y))
        case .rectangle:
            guard let p1 = points.first, let p2 = points.last, points.count >= 2 else { return nil }
            return .rectangle(CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y)))
        case .angle:
            return points.count >= 3 ? .angle(points[0], points[1], points[2]) : nil
        case .pointer, .eraser:
            return nil
        }
    }
    
    public func angleValue(for annotation: Annotation) -> CGFloat? {
        guard case .angle(let p1, let p2, let p3) = annotation.type else { return nil }
        return motionEngine.calculateAngle(p1: p1, p2: p2, p3: p3)
    }
    
    public func annotations(for frameTime: Double, tolerance: Double = 0.1) -> [Annotation] {
        annotations.filter { abs($0.frameTime - frameTime) < tolerance }
    }
    
    public func removeAnnotation(_ annotation: Annotation) {
        annotations.removeAll { $0.id == annotation.id }
        undoStack.removeAll { $0.annotationID == annotation.id }
        if selectedID == annotation.id { clearSelection() }
        updateCanUndo()
    }

    public func clearAll() {
        annotations.removeAll()
        undoStack.removeAll { $0.annotationID != nil }
        clearSelection()
        updateCanUndo()
    }

    public func undo() {
        while let entry = undoStack.popLast() {
            switch entry {
            case .annotation(let id):
                guard let index = annotations.firstIndex(where: { $0.id == id }) else { continue }
                annotations.remove(at: index)
                finishUndo()
                return
            case .transform(let id, let before, _):
                guard let index = annotations.firstIndex(where: { $0.id == id }) else { continue }
                annotations[index].type = before
                finishUndo()
                return
            case .erase(let annotation, let index):
                annotations.insert(annotation, at: min(index, annotations.count))
                finishUndo()
                return
            case .trim(let previous):
                trim = previous
                finishUndo()
                return
            }
        }
        // Nothing on the stack took effect; fall back to removing the newest annotation.
        if !annotations.isEmpty { annotations.removeLast() }
        finishUndo()
    }

    private func finishUndo() {
        if let id = selectedID, !annotations.contains(where: { $0.id == id }) {
            selectedID = nil
        }
        updateCanUndo()
    }

    private func updateCanUndo() {
        canUndo = !annotations.isEmpty || undoStack.contains { $0.isTrim || $0.isAnnotationEdit }
    }
}
