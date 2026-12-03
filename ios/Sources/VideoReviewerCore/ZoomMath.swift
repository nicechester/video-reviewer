import CoreGraphics

/// Clamps a zoom factor to `min...max`. Non-finite input returns `min`. If `max` is below `min`, `min` is used for both bounds.
public func clampZoomFactor(_ factor: CGFloat, min: CGFloat, max: CGFloat) -> CGFloat {
    guard factor.isFinite else { return min }
    let upper = max < min ? min : max
    return Swift.min(Swift.max(factor, min), upper)
}

/// Applies a pinch scale to the zoom factor captured at gesture start. A non-positive or non-finite scale leaves `base` unchanged.
public func zoomFactor(base: CGFloat, pinchScale: CGFloat, min: CGFloat, max: CGFloat) -> CGFloat {
    let scale = (pinchScale.isFinite && pinchScale > 0) ? pinchScale : 1
    return clampZoomFactor(base * scale, min: min, max: max)
}
