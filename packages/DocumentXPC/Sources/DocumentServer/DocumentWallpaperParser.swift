import AppKit
import Svg
import DocumentPreviewCore
import DocumentXPC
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
        var bitmap: (image: CGImage, size: CGSize)?
        if input.render, let rep = NSBitmapImageRep(data: data), let image = rep.cgImage {
            bitmap = (image, rep.size)
        }
        guard bitmap != nil || DocumentSVGPreflight.isAcceptable(data) else { return nil }
        var slots: [[String: Any]] = []
        if let pattern = input.pattern {
            guard let pixels = pattern.makeImage() else { return nil }
            slots.append(["cgImage": pixels, "pattern": NSNumber(value: true)])
        }
        var preview: DocumentImagePreview?
        if input.render {
            let raster: CGImage
            let size: CGSize
            if let bitmap {
                raster = bitmap.image
                size = bitmap.size
            } else {
                guard let pixels = createSvgImageNanoAtScale(data, input.size, slots, input.scale) else { return nil }
                raster = pixels
                size = input.size
            }
            guard let value = DocumentImagePreview(image: raster, size: size) else { return nil }
            preview = value
        }
        var metadata: DocumentWallpaperMetadata?
        if !input.render, let value = svgSlotsDataFromSVG(data, input.size) {
            guard let bytes = try? JSONSerialization.data(withJSONObject: value), bytes.count <= 2 * 1024 * 1024,
                  let decoded = try? JSONDecoder().decode(DocumentWallpaperMetadata.self, from: bytes), decoded.isValid else { return nil }
            metadata = decoded
        }
        return DocumentWallpaperResult(image: preview, metadata: metadata)
    }
}
