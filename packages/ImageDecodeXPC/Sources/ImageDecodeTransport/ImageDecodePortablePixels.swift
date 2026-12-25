#if !canImport(CoreGraphics)
import Foundation
import PlatformServices

struct ImageDecodeAttachments {
    private var carried: IsolatedBulkMessage?

    static func read(_ message: IsolatedMessage) -> (Data, Self)? {
        guard let parts = IsolatedBulkMessage(message), ImageDecodeLimits.validReplyPayload(byteCount: parts.count, hasSurface: false) else { return nil }
        return (parts.head, Self(carried: parts.count > 0 ? parts : nil))
    }

    init(carried: IsolatedBulkMessage? = nil) { self.carried = carried }

    var count: Int? { carried?.count }
    func copyPixels() -> Data? { carried?.copyBytes() }
    func message(head: Data, pixels: Data?) -> IsolatedMessage { IsolatedMessage(head: head, bulk: pixels ?? Data()) }
}

extension ImageDecodeReply {
    var hasPixels: Bool { pixelCount != nil }
    var hasOneCarrier: Bool { true }
    func raster(_ layout: ImageDecodeLayout, colorSpace: PlatformColorSpace) -> PlatformImage? { carriedRaster(layout, colorSpace: colorSpace) }
}

extension ImageDecodeRequest {
    static func source(of parts: IsolatedBulkMessage) -> Data? { parts.copyBytes() }
    static func hasOnlyBytes(_ parts: IsolatedBulkMessage) -> Bool { true }
}

extension ImageDecodeLimits {
    static let maximumCarriedBytes = IsolatedInlineBulk.maximumBytes
    static let surfaceAttachments = IsolatedAttachmentCount.none
    static func alignedRow(_ bytes: Int) -> Int { bytes }
    static func acceptsProfile(_ profile: Data) -> Bool {
        profile == PlatformColorSpace.sRGB.portableProfile || profile == PlatformColorSpace.displayP3.portableProfile
    }
}
#endif
