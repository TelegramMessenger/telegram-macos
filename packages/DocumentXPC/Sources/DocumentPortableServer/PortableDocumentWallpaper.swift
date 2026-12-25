import BoundedInflateNative
import DocumentImportCore
import DocumentMessages
import DocumentRecords
import Foundation
import PlatformServices
import Svg

enum PortableDocumentWallpaper {
    private static let imageReplyOverhead = 16 + DocumentImageWire.previewHeaderBytes

    static func answer(_ data: Data) -> Result<Data, IsolatedFailureCode> {
        guard let input = DocumentWallpaperWire.decodeInput(data),
              let xml = input.decompressedData(using: { NativeBoundedInflate.decompress($0, format: .gzip, maximumOutputSize: $1) }) else { return .failure(.malformedInput) }
        guard DocumentSVGPreflight.isAcceptable(xml) else { return .failure(.unsupportedInput) }
        let output: Result<DocumentWallpaperResult, IsolatedFailureCode>
        if input.render {
            let width = Int(ceil(input.size.width * input.scale)), height = Int(ceil(input.size.height * input.scale))
            guard width * height * 4 <= min(DocumentTextAttachment.maximumBytes, IsolatedMessage.maximumInlineBytes - imageReplyOverhead) else { return .failure(.resourceLimit) }
            var slots: [SvgSlotImage] = []
            if let pattern = input.pattern {
                guard let image = SvgImage(width: pattern.width, height: pattern.height, bytesPerRow: pattern.width * 4, pixels: PortableDocumentPicture.swapRedBlue(Array(pattern.data))) else { return .failure(.malformedInput) }
                slots.append(SvgSlotImage(image, isPattern: true))
            }
            output = PortableDocumentPicture.limited(xml) {
                guard let raster = createSvgImageNanoAtScale(xml, input.size, slots, input.scale),
                      raster.width == width, raster.height == height, raster.bytesPerRow == width * 4, raster.pixels.count == width * height * 4 else { return nil }
                let preview = DocumentImagePreview(data: Data(PortableDocumentPicture.swapRedBlue(raster.pixels)), width: width, height: height, size: input.size)
                return DocumentWallpaperResult(image: preview, metadata: nil)
            }
        } else {
            output = PortableDocumentPicture.limited(xml) {
                guard let values = svgSlotsDataFromSVG(xml, input.size) else { return DocumentWallpaperResult(image: nil, metadata: nil) }
                return DocumentWallpaperMetadata.decode(jsonObject: values).map { DocumentWallpaperResult(image: nil, metadata: $0) }
            }
        }
        guard case let .success(result) = output else { return output.map { _ in Data() } }
        guard let reply = DocumentWallpaperWire.encode(result) else { return .failure(.malformedInput) }
        guard reply.count <= IsolatedMessage.maximumInlineBytes else { return .failure(.resourceLimit) }
        return .success(reply)
    }
}
