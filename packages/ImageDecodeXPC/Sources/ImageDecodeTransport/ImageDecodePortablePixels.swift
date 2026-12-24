#if !canImport(IsolatedBulk)
import Foundation
import PlatformServices

typealias ImageDecodeBulkMessage = IsolatedInlineBulk

struct ImageDecodeAttachments {
    private var carried: ImageDecodeBulkMessage?

    static func read(_ message: IsolatedMessage) -> (Data, Self)? {
        guard let parts = ImageDecodeBulkMessage(message), ImageDecodeLimits.validReplyPayload(byteCount: parts.count, hasSurface: false) else { return nil }
        return (parts.head, Self(carried: parts.count > 0 ? parts : nil))
    }

    init(carried: ImageDecodeBulkMessage? = nil) { self.carried = carried }

    var count: Int? { carried?.count }
    func copyPixels() -> Data? { carried?.copyBytes() }
    func message(head: Data, pixels: Data?) -> IsolatedMessage { IsolatedInlineBulk.message(head: head, bulk: pixels ?? Data()) }
}

extension ImageDecodeReply {
    var hasPixels: Bool { pixelCount != nil }
    var hasOneCarrier: Bool { true }
    func hasValidSurface(bytesPerPixel: Int, maximumPixelSize: Int) -> Bool { true }
    func raster(_ layout: ImageDecodeLayout, colorSpace: PlatformColorSpace) -> PlatformImage? { carriedRaster(layout, colorSpace: colorSpace) }
}

extension ImageDecodeRequest {
    static func source(of parts: ImageDecodeBulkMessage) -> Data? { parts.copyBytes() }
    static func hasOnlyBytes(_ parts: ImageDecodeBulkMessage) -> Bool { true }
    static func bulkMessage(head: Data, bulk: Data) -> IsolatedMessage { IsolatedInlineBulk.message(head: head, bulk: bulk) }
}

extension ImageDecodeLimits {
    static let maximumCarriedBytes = IsolatedInlineBulk.maximumBytes
    static let surfaceAttachments = IsolatedAttachmentCount.none
    static func alignedRow(_ bytes: Int) -> Int { bytes }
    static func acceptsProfile(_: Data) -> Bool { false }
}
#endif
