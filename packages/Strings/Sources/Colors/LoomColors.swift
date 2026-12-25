#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import PlatformServices

public extension PlatformColor {
    init(_ color: LoomColor) { self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha) }

    var cgColor: LoomColor {
        let color = sRGB
        return LoomColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alpha)
    }
}

public extension PlatformColorSpace {
    init?(_ space: LoomColorSpace) { self = .named(space.name) }

    var cgColorSpace: LoomColorSpace? {
        guard case let .named(name) = self else { return nil }
        return LoomColorSpace(name: name)
    }
}

extension LoomPixelImage: @retroactive PlatformImageSource {
    public var platformImage: PlatformImage { PlatformImage(self) }
}

public extension PlatformImage {
    init(_ image: LoomPixelImage) {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(image.width * image.height * 4)
        for row in 0 ..< image.height {
            for pixel in stride(from: row * image.bytesPerRow, to: row * image.bytesPerRow + image.width * 4, by: 4) {
                bytes += [image.pixels[pixel + 2], image.pixels[pixel + 1], image.pixels[pixel], image.pixels[pixel + 3]]
            }
        }
        self.init(width: image.width, height: image.height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes)))!
    }

    var cgImage: LoomPixelImage? {
        guard let buffer = storage as? PlatformPixelBuffer, buffer.layout.width == width, buffer.layout.height == height else { return converted }
        return buffer.native(\.image.converted)
    }

    private var converted: LoomPixelImage? {
        guard var bytes = pixels(width: width, height: height, colorSpace: .sRGB).map({ [UInt8]($0.premultipliedRGBA) }) else { return nil }
        for index in stride(from: 0, to: bytes.count - 3, by: 4) { bytes.swapAt(index, index + 2) }
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: bytes)
    }
}
#endif
