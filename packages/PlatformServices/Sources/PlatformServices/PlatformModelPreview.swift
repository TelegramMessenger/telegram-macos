import Foundation

public protocol PlatformModelPreview: AnyObject {
    func makeModel(_ payload: Data) -> AnyObject?
    func renderSnapshot(model: AnyObject, radius: Float, size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot?
}

public extension Platform {
    static var modelPreview: PlatformModelPreview?
}

public final class PlatformModelSnapshot {
    public let image: AnyObject
    public let size: CGSize
    public let pixelsWide: Int, pixelsHigh: Int, byteCost: Int

    public init(image: AnyObject, size: CGSize, pixelsWide: Int = 0, pixelsHigh: Int = 0, bytesPerRow: Int = 0) {
        self.image = image
        self.size = size
        self.pixelsWide = pixelsWide
        self.pixelsHigh = pixelsHigh
        let pixelBytes = (bytesPerRow > 0 ? bytesPerRow : pixelsWide * 4) * pixelsHigh
        let fallback = Int(ceil(size.width) * ceil(size.height)) * 4
        self.byteCost = max(1, pixelBytes > 0 ? pixelBytes : fallback)
    }
}
