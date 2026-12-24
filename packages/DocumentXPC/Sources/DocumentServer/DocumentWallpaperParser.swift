import Foundation
import Svg
import DocumentXPC
import MacPixels
import PlatformServices
import DocumentImportCore
import BoundedInflateNative

extension DocumentParser {
    static func wallpaperSVG(_ input: DocumentWallpaperInput) -> DocumentWallpaperResult? {
        guard input.isValid else { return nil }
        let data: Data
        if input.data.starts(with: [0x1f, 0x8b]) {
            guard let expanded = NativeBoundedInflate.decompress(input.data, format: .gzip, maximumOutputSize: 8 * 1024 * 1024) else { return nil }
            data = expanded
        } else {
            data = input.data
        }
        guard DocumentSVGPreflight.isAcceptable(data) else {
            guard input.render else { return nil }
            let bitmap = DocumentFaviconInput(data: data, size: input.size, scale: input.scale, allowSVG: false)
            return renderFavicon(bitmap, bitmapOnly: true).map { DocumentWallpaperResult(image: $0, metadata: nil) }
        }
        var slots: [SvgSlotImage] = []
        if let pattern = input.pattern {
            guard let pixels = pattern.makeImage()?.cgImage else { return nil }
            slots.append(SvgSlotImage(pixels, isPattern: true))
        }
        var preview: DocumentImagePreview?
        if input.render {
            guard let raster = createSvgImageNanoAtScale(data, input.size, slots, input.scale),
                  let value = DocumentImagePreview(image: PlatformImage(raster), size: input.size) else { return nil }
            preview = value
        }
        var metadata: DocumentWallpaperMetadata?
        if !input.render, let value = svgSlotsDataFromSVG(data, input.size) {
            guard JSONSerialization.isValidJSONObject(value), let bytes = try? JSONSerialization.data(withJSONObject: value), bytes.count <= 2 * 1024 * 1024,
                  let decoded = try? JSONDecoder().decode(DocumentWallpaperMetadata.self, from: bytes), decoded.isValid else { return nil }
            metadata = decoded
        }
        return DocumentWallpaperResult(image: preview, metadata: metadata)
    }
}
