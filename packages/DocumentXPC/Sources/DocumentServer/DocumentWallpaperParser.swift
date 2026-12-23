import Foundation
import ImageIO
import Svg
import DocumentXPC
import BoundedInflateNative

extension DocumentParser {
    static func preparedSVG(_ input: DocumentFaviconInput) -> DocumentImagePreview? {
        guard input.isValid, input.data.count <= 8 * 1024 * 1024, validPreparedSVG(input.data),
              let raster = createPreparedSvgImage(input.data, input.size, .clear, input.scale) else { return nil }
        return DocumentImagePreview(image: raster, size: CGSize(width: raster.width, height: raster.height))
    }

    static func validPreparedSVG(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return false }
        func word(_ offset: Int) -> UInt32 {
            return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
        }
        guard (1...4096).contains(Int(word(0))) && (1...4096).contains(Int(word(4))) else { return false }
        var offset = 8
        while offset < bytes.count {
            let command = bytes[offset]
            offset += 1
            let count: Int
            let floats: [Int]
            switch command {
            case 1: count = 1; floats = []
            case 2: count = 11; floats = [1, 5]
            case 3, 7 ... 10: count = 0; floats = []
            case 4, 5: count = 8; floats = [0, 4]
            case 6: count = 24; floats = [0, 4, 8, 12, 16, 20]
            default: return false
            }
            guard count <= bytes.count - offset else { return false }
            for index in floats {
                let value = Float(bitPattern: word(offset + index))
                guard value.isFinite, abs(value) <= 1_000_000 else { return false }
            }
            if command == 2 && (bytes[offset + 9] > 2 || bytes[offset + 10] > 2) { return false }
            offset += count
        }
        return true
    }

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
        if input.render, let source = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            bitmap = (image, bitmapLogicalSize(source: source, image: image))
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

    private static func bitmapLogicalSize(source: CGImageSource, image: CGImage) -> CGSize {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpiWidth = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
        let dpiHeight = (properties?[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? 0
        let width = dpiWidth > 0 ? CGFloat(image.width) * 72.0 / CGFloat(dpiWidth) : CGFloat(image.width)
        let height = dpiHeight > 0 ? CGFloat(image.height) * 72.0 / CGFloat(dpiHeight) : CGFloat(image.height)
        return CGSize(width: width, height: height)
    }
}
