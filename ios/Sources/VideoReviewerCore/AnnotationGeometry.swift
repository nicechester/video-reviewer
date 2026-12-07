import Foundation
import CoreGraphics

/// Pure geometry for annotations: hit testing, centroids, and move, resize and rotate transforms.
public enum AnnotationGeometry {
    /// Touch slop around a shape, in the same units as the shape's coordinates. The slop is 12 pt or more,
    /// and thicker lines get a larger target. `pointsPerUnit` is how many points one unit is (1 means points).
    public static func tolerance(lineWidth: CGFloat, pointsPerUnit: CGFloat = 1) -> CGFloat {
        max(12, lineWidth / 2 + 8) / max(pointsPerUnit, .ulpOfOne)
    }

    /// Whether a point lands on a shape. Circles and rectangles are hit only on their outline.
    public static func hitTest(_ type: AnnotationType, lineWidth: CGFloat, at point: CGPoint, pointsPerUnit: CGFloat = 1) -> Bool {
        let tol = tolerance(lineWidth: lineWidth, pointsPerUnit: pointsPerUnit)
        switch type {
        case .line(let start, let end):
            return distance(from: point, toSegment: start, end) <= tol
        case .freehand(let points):
            if points.count == 1 {
                return gap(point, points[0]) <= tol
            }
            return zip(points, points.dropFirst()).contains { distance(from: point, toSegment: $0, $1) <= tol }
        case .circle(let center, let radius):
            return abs(gap(point, center) - radius) <= tol
        case .rectangle(let rect):
            let bounds = rect.standardized
            guard bounds.insetBy(dx: -tol, dy: -tol).contains(point) else { return false }
            if bounds.width < 2 * tol || bounds.height < 2 * tol {
                return true
            }
            return !bounds.insetBy(dx: tol, dy: tol).contains(point)
        case .angle(let p1, let p2, let p3):
            return distance(from: point, toSegment: p1, p2) <= tol
                || distance(from: point, toSegment: p2, p3) <= tol
                || gap(point, p2) <= tol
        }
    }

    /// Returns the id of the topmost annotation under the point, or nil.
    public static func hit(in annotations: [Annotation], at point: CGPoint, pointsPerUnit: CGFloat = 1) -> UUID? {
        annotations.reversed().first { hitTest($0.type, lineWidth: $0.lineWidth, at: point, pointsPerUnit: pointsPerUnit) }?.id
    }

    /// Shortest distance from a point to a segment. A zero-length segment is treated as a point.
    public static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return gap(point, a) }
        let t = min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared, 0), 1)
        return gap(point, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    /// The point used as the pivot for resizing. Lines use the midpoint, freehand and angle use the
    /// mean of their points, circles use their centre, and rectangles use their centre.
    public static func centroid(of type: AnnotationType) -> CGPoint {
        switch type {
        case .line(let start, let end):
            return CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        case .freehand(let points):
            // A closing point that repeats the first one (as rotated rectangles have) is not counted twice.
            if points.count > 1, points.first == points.last {
                return mean(of: Array(points.dropLast()))
            }
            return mean(of: points)
        case .circle(let center, _):
            return center
        case .rectangle(let rect):
            return CGPoint(x: rect.midX, y: rect.midY)
        case .angle(let p1, let p2, let p3):
            return mean(of: [p1, p2, p3])
        }
    }

    /// The size used for the minimum and maximum resize limits: the largest bounding-box dimension,
    /// or the diameter for circles. Zero for empty shapes.
    public static func characteristicSize(of type: AnnotationType) -> CGFloat {
        switch type {
        case .line(let start, let end):
            return extent(of: [start, end])
        case .freehand(let points):
            return extent(of: points)
        case .circle(_, let radius):
            return radius * 2
        case .rectangle(let rect):
            return max(rect.width, rect.height)
        case .angle(let p1, let p2, let p3):
            return extent(of: [p1, p2, p3])
        }
    }

    public static func translated(_ type: AnnotationType, by offset: CGSize) -> AnnotationType {
        func move(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x + offset.width, y: p.y + offset.height)
        }
        switch type {
        case .freehand(let points):
            return .freehand(points.map(move))
        case .line(let start, let end):
            return .line(move(start), move(end))
        case .circle(let center, let radius):
            return .circle(center: move(center), radius: radius)
        case .rectangle(let rect):
            return .rectangle(rect.offsetBy(dx: offset.width, dy: offset.height))
        case .angle(let p1, let p2, let p3):
            return .angle(move(p1), move(p2), move(p3))
        }
    }

    /// Scales every point as `center + (p - center) * factor`. Circle radius and rectangle size scale by
    /// `factor`. When `center` is the shape's centroid, circle and rectangle centres stay fixed.
    public static func scaled(_ type: AnnotationType, by factor: CGFloat, about center: CGPoint) -> AnnotationType {
        guard factor != 1 else { return type }
        func scale(_ p: CGPoint) -> CGPoint {
            CGPoint(x: center.x + (p.x - center.x) * factor, y: center.y + (p.y - center.y) * factor)
        }
        switch type {
        case .freehand(let points):
            return .freehand(points.map(scale))
        case .line(let start, let end):
            return .line(scale(start), scale(end))
        case .circle(let c, let radius):
            return .circle(center: scale(c), radius: radius * factor)
        case .rectangle(let rect):
            let origin = scale(rect.origin)
            return .rectangle(CGRect(x: origin.x, y: origin.y, width: rect.width * factor, height: rect.height * factor))
        case .angle(let p1, let p2, let p3):
            return .angle(scale(p1), scale(p2), scale(p3))
        }
    }

    /// Rotates every point about `pivot` by `angle` radians. A positive angle is clockwise on screen (y down),
    /// matching SwiftUI's RotateGesture. A rectangle becomes a closed freehand polygon, since a CGRect cannot rotate.
    public static func rotated(_ type: AnnotationType, by angle: CGFloat, about pivot: CGPoint) -> AnnotationType {
        guard angle != 0 else { return type }
        let cosAngle = cos(angle)
        let sinAngle = sin(angle)
        func rotate(_ p: CGPoint) -> CGPoint {
            let dx = p.x - pivot.x
            let dy = p.y - pivot.y
            return CGPoint(x: pivot.x + dx * cosAngle - dy * sinAngle, y: pivot.y + dx * sinAngle + dy * cosAngle)
        }
        switch type {
        case .freehand(let points):
            return .freehand(points.map(rotate))
        case .line(let start, let end):
            return .line(rotate(start), rotate(end))
        case .circle(let center, let radius):
            return .circle(center: rotate(center), radius: radius)
        case .rectangle(let rect):
            let r = rect.standardized
            let corners = [
                CGPoint(x: r.minX, y: r.minY),
                CGPoint(x: r.maxX, y: r.minY),
                CGPoint(x: r.maxX, y: r.maxY),
                CGPoint(x: r.minX, y: r.maxY)
            ].map(rotate)
            return .freehand(corners + [corners[0]])
        case .angle(let p1, let p2, let p3):
            return .angle(rotate(p1), rotate(p2), rotate(p3))
        }
    }

    private static func gap(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    private static func mean(of points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let count = CGFloat(points.count)
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }

    private static func extent(of points: [CGPoint]) -> CGFloat {
        guard let first = points.first else { return 0 }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return max(maxX - minX, maxY - minY)
    }
}
