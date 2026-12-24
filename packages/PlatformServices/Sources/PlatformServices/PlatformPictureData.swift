import Foundation

public extension PlatformServicing {
    func image(_ nativeImage: AnyObject) -> PlatformImage? { PlatformImage(memory: nativeImage) }

    func averageColor(of nativeImage: AnyObject, in space: PlatformColorSpace) -> PlatformColor? {
        image(nativeImage)?.pixels?.averageColor(in: space)
    }

    func pngData(_ nativeImage: AnyObject) -> Data? {
        guard let image = image(nativeImage), let pixels = image.pixels?.converted(to: .sRGB) else { return nil }
        return PlatformPNG.encode(width: image.width, height: image.height, pixels: pixels)
    }

    func jpegData(_ nativeImage: AnyObject, quality: Float) -> Data? {
        guard (0...1).contains(quality), let image = image(nativeImage), let pixels = image.pixels?.converted(to: .sRGB) else { return nil }
        let bytes = pixels.premultipliedRGBA, row = image.width * 4
        guard bytes.count == row * image.height else { return nil }
        return PlatformPhotoJPEG.encode(width: image.width, height: image.height, quality: quality, layout: .premultipliedRGBA) {
            [UInt8](bytes.dropFirst($0.lowerBound * row).prefix($0.count * row))
        }
    }

    func jpegData(_ nativeImage: AnyObject, quality: Float, preservingColorProfile: Bool) -> Data? {
        guard preservingColorProfile else { return jpegData(nativeImage, quality: quality) }
        guard (0...1).contains(quality), let image = image(nativeImage), let pixels = image.pixels else { return nil }
        return PlatformJPEG.encode(width: image.width, height: image.height, pixels: pixels, quality: Double(quality), tagged: true)
    }

    func jpegData(_ nativeImage: AnyObject, quality: Double, maximumPixelSize: Int?) -> Data? {
        guard (0...1).contains(quality), (maximumPixelSize ?? 1) > 0, let image = image(nativeImage),
              image.height > 0, image.width <= (16 << 20) / image.height else { return nil }
        let side = max(image.width, image.height), ratio = min(1, Double(maximumPixelSize ?? side) / Double(side))
        let width = max(1, Int((Double(image.width) * ratio).rounded()))
        let height = max(1, Int((Double(image.height) * ratio).rounded()))
        guard let pixels = ratio == 1 ? image.pixels : image.pixels(width: width, height: height) else { return nil }
        return PlatformJPEG.encode(width: width, height: height, pixels: pixels, quality: quality, tagged: true)
    }

    func tiffData(_ nativeImage: AnyObject) -> Data? {
        guard let image = image(nativeImage), let pixels = image.pixels else { return nil }
        return PlatformTIFF.encode(width: image.width, height: image.height, pixels: pixels)
    }

    func imageData(_ nativeImage: AnyObject, typeIdentifier: String) -> Data? {
        switch typeIdentifier {
        case "public.png": return pngData(nativeImage)
        case "public.jpeg": return jpegData(nativeImage, quality: 0.9, preservingColorProfile: true)
        case "public.tiff": return tiffData(nativeImage)
        default: return nil
        }
    }
}
