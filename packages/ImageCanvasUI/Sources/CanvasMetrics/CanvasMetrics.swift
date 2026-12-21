public enum CanvasMetrics {
    public enum Brush: Sendable {
        case marker
        case pen
    }

    public static func strokeWidth(_ brush: Brush, normalized: Double, width: Double, height: Double) -> Double {
        let longSide = max(width, height)
        let bounds = brush == .marker
            ? (max(10, longSide * 0.01), max(20, longSide * 0.09))
            : (max(1, longSide * 0.002), max(10, longSide * 0.07))
        return bounds.0 + (bounds.1 - bounds.0) * normalized
    }

    public static func entityLineWidth(normalized: Double, width: Double, height: Double) -> Double {
        let minimum = max(10, max(width, height) * 0.01)
        return minimum + (max(10, max(width, height) * 0.05) - minimum) * normalized
    }

    public static func unit(width: Double, height: Double) -> Double {
        max(width, height) / 1920
    }
}
