#if os(Linux) || os(Windows)
import BoundedInflateNative
import DocumentImportCore
import DocumentMessages
import DocumentRecords
import Foundation
import PlatformServices
import Svg

enum PortableDocumentWallpaper {
    private static let maximumSVGBytes = 8 * 1024 * 1024
    private static let imageReplyOverhead = 16 + 36

    static func answer(_ data: Data) -> Result<Data, IsolatedFailureCode> {
        guard let input = DocumentWallpaperWire.decodeInput(data) else { return .failure(.malformedInput) }
        let xml: Data
        if input.data.starts(with: [0x1f, 0x8b]) {
            guard let expanded = NativeBoundedInflate.decompress(input.data, format: .gzip, maximumOutputSize: maximumSVGBytes) else { return .failure(.malformedInput) }
            xml = expanded
        } else {
            xml = input.data
        }
        guard DocumentSVGPreflight.isAcceptable(xml) else { return .failure(.unsupportedInput) }
        let parserBytes = max(1 << 20, min(128 << 20, xml.count * 64))
        SvgSetWorkingMemoryLimit(UInt(parserBytes))
        defer { SvgSetWorkingMemoryLimit(0) }
        let result: DocumentWallpaperResult
        if input.render {
            let width = Int(ceil(input.size.width * input.scale)), height = Int(ceil(input.size.height * input.scale))
            guard width * height * 4 <= min(DocumentTextAttachment.maximumBytes, IsolatedMessage.maximumInlineBytes - imageReplyOverhead) else { return .failure(.resourceLimit) }
            var slots: [SvgSlotImage] = []
            if let pattern = input.pattern {
                guard let image = SvgImage(width: pattern.width, height: pattern.height, bytesPerRow: pattern.width * 4, pixels: swapRedBlue(Array(pattern.data))) else { return .failure(.malformedInput) }
                slots.append(SvgSlotImage(image, isPattern: true))
            }
            let raster = createSvgImageNanoAtScale(xml, input.size, slots, input.scale)
            guard !SvgWorkingMemoryLimitExceeded() else { return .failure(.resourceLimit) }
            guard let raster, raster.width == width, raster.height == height, raster.bytesPerRow == width * 4, raster.pixels.count == width * height * 4 else { return .failure(.malformedInput) }
            let preview = DocumentImagePreview(data: Data(swapRedBlue(raster.pixels)), width: width, height: height, size: input.size)
            result = DocumentWallpaperResult(image: preview, metadata: nil)
        } else {
            let values = svgSlotsDataFromSVG(xml, input.size)
            guard !SvgWorkingMemoryLimitExceeded() else { return .failure(.resourceLimit) }
            var metadata: DocumentWallpaperMetadata?
            if let values {
                guard JSONSerialization.isValidJSONObject(values), let bytes = try? JSONSerialization.data(withJSONObject: values), bytes.count <= 2 * 1024 * 1024,
                      let decoded = try? JSONDecoder().decode(DocumentWallpaperMetadata.self, from: bytes), decoded.isValid else { return .failure(.malformedInput) }
                metadata = decoded
            }
            result = DocumentWallpaperResult(image: nil, metadata: metadata)
        }
        guard let reply = DocumentWallpaperWire.encode(result) else { return .failure(.malformedInput) }
        guard reply.count <= IsolatedMessage.maximumInlineBytes else { return .failure(.resourceLimit) }
        return .success(reply)
    }

    private static func swapRedBlue(_ pixels: [UInt8]) -> [UInt8] {
        var pixels = pixels
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
        return pixels
    }
}
#endif
