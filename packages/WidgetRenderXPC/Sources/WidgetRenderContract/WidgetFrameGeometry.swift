import Foundation

public enum WidgetRenderLimits {
    public static let slots = 4
    public static let initialSlots = 2
    public static let maxPixels = 4096 * 16384
    public static let maxHeight: Double = 16384
    public static let maxPayloadBytes = 4 * 1024 * 1024

    public static func accepts(slot: Int) -> Bool {
        return slot >= 0 && slot < slots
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
