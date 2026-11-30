import Foundation
import CoreGraphics
import AVFoundation

/// Core engine for video metadata analysis, frame scrubbing calculations, and mirror/flip transformations.
public struct MotionEngine {
    public init() {}
    
    /// Calculates the horizontal flipped transform for left-handed users or mirror comparisons.
    public func mirrorTransform(for size: CGSize) -> CGAffineTransform {
        return CGAffineTransform(scaleX: -1.0, y: 1.0)
            .translatedBy(x: -size.width, y: 0)
    }
    
    /// Computes angle between three points (useful for posture and joint analysis).
    public func calculateAngle(p1: CGPoint, p2: CGPoint, p3: CGPoint) -> CGFloat {
        let v1 = CGVector(dx: p1.x - p2.x, dy: p1.y - p2.y)
        let v2 = CGVector(dx: p3.x - p2.x, dy: p3.y - p2.y)
        
        let dot = v1.dx * v2.dx + v1.dy * v2.dy
        let mag1 = sqrt(v1.dx * v1.dx + v1.dy * v1.dy)
        let mag2 = sqrt(v2.dx * v2.dx + v2.dy * v2.dy)
        
        guard mag1 > 0, mag2 > 0 else { return 0 }
        
        let rad = acos(max(-1.0, min(1.0, dot / (mag1 * mag2))))
        return rad * 180.0 / .pi
    }
}
