#if !os(macOS)
import Foundation
import LoomApp; import LoomCore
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

private extension [UInt8] {
    mutating func swapRedAndBlue() {
        for index in stride(from: 0, to: count - 3, by: 4) {
            let blue = self[index]
            self[index] = self[index + 2]
            self[index + 2] = blue
        }
    }
}

public extension PlatformImage {
    init(_ image: LoomPixelImage) {
        let row = image.width * 4, source = image.pixels
        var bytes = source
        if source.count != row * image.height {
            bytes.removeAll(keepingCapacity: true)
            for line in 0 ..< image.height { bytes += source[line * image.bytesPerRow ..< line * image.bytesPerRow + row] }
        }
        bytes.swapRedAndBlue()
        self.init(width: image.width, height: image.height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes)))!
    }

    var cgImage: LoomPixelImage? {
        guard let buffer = storage as? PlatformPixelBuffer, buffer.layout.width == width, buffer.layout.height == height else { return converted }
        return buffer.native(\.image.converted)
    }

    private var converted: LoomPixelImage? {
        guard var bytes = pixels(width: width, height: height, colorSpace: .sRGB).map({ [UInt8]($0.premultipliedRGBA) }) else { return nil }
        bytes.swapRedAndBlue()
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: bytes)
    }
}
#endif
