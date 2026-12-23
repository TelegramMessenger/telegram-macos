import Foundation

public enum WidgetRenderLimits {
    public static let slots = 4
    public static let initialSlots = 2
    public static let maxWidth: Double = 4096
    public static let maxPixels = 4096 * 16384
    public static let maxHeight: Double = 16384
    public static let windowThreshold: Double = 1536
    public static let maxPayloadBytes = 4 * 1024 * 1024
    public static let maxMessageBytes = 4 << 20
    public static let maxSelectedText = 1 << 20
    public static let maxRegions = 256
    public static let maxSurfaces = 8
    public static let maxPendingPayloads = 64
    public static let maxPendingPayloadBytes = 64 * 1024 * 1024

    public static func boundedText(_ text: String, bytes: Int) -> String {
        guard bytes > 0 else { return "" }
        guard text.utf8.count > bytes else { return text }
        var end = text.utf8.index(text.utf8.startIndex, offsetBy: bytes)
        while end.samePosition(in: text.unicodeScalars) == nil {
            text.utf8.formIndex(before: &end)
        }
        return String(text[..<end])
    }

    public static func accepts(slot: Int) -> Bool {
        return slot >= 0 && slot < slots
    }

    public static func acceptsSize(width: Double, height: Double, scale: Double) -> Bool {
        return width.isFinite && height.isFinite && scale.isFinite && width > 0 && width <= maxWidth && height > 0 && height <= maxHeight && scale >= 1 && scale <= 4
    }

    public static func acceptsViewport(top: Double, height: Double) -> Bool {
        return top.isFinite && height.isFinite && top > -maxHeight && top <= maxHeight && height > 0 && height <= maxHeight
    }
}

public struct WidgetFrameGeometry {
    public let scale: CGFloat
    public let top: CGFloat
    public let height: CGFloat
    public let shownSize: CGSize
    public let surfaceSize: CGSize

    public init?(width: Double, height: Double, top: Double, pixelWidth: Int, pixelHeight: Int) {
        guard width.isFinite, height.isFinite, top.isFinite, width >= 1, height > 0, height <= WidgetRenderLimits.maxHeight, top >= 0, top < height else {
            return nil
        }
        scale = min(4, max(1, CGFloat(pixelWidth) / CGFloat(width)))
        self.top = CGFloat(top)
        self.height = CGFloat(height)
        surfaceSize = CGSize(width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale)
        shownSize = CGSize(width: min(CGFloat(width), surfaceSize.width), height: min(CGFloat(height - top), surfaceSize.height))
    }
}
