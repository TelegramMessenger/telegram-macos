import Foundation

public protocol PlatformBitmapSnapshotSource: AnyObject {
    var frozenBitmap: PlatformBitmapSnapshot? { get }
}

public final class PlatformBitmapSnapshot {
    public let image: PlatformImage
    public let size: CGSize
    public let byteCount: Int

    public init?(image: PlatformImage, size: CGSize, bytesPerRow: Int) {
        let bytes = bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard image.width > 0, image.height > 0, image.scale.isFinite, image.scale > 0,
              size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0, bytesPerRow > 0, !bytes.overflow else { return nil }
        self.image = image
        self.size = size
        self.byteCount = bytes.partialValue
    }
}
