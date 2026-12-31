import Foundation
import LoomApp; import LoomCore
import LoomUI

extension AIDuckRemote.Configuration {
    init(width: Int, height: Int, colorSpace: LoomColorSpace?) {
        self.init(width: width, height: height, space: AIDuckRemote.wireSpace(colorSpace), target: colorSpace)
    }
}

extension AIDuckRemote {
    static func wireSpace(_ colorSpace: LoomColorSpace?) -> DuckWire.ColorSpace {
        return colorSpace?.name == LoomColorSpace.displayP3 ? .displayP3 : .sRGB
    }

    static func sameSpace(_ lhs: LoomColorSpace, _ rhs: LoomColorSpace) -> Bool {
        return lhs === rhs || CFEqual(lhs, rhs) || (lhs.name != nil && lhs.name == rhs.name)
    }

    static func cgSpace(_ space: DuckWire.ColorSpace) -> LoomColorSpace? {
        return LoomColorSpace(name: space == .displayP3 ? LoomColorSpace.displayP3 : LoomColorSpace.sRGB)
    }

    static func makeImage(_ pixels: AIDuckPixels, target: LoomColorSpace?) -> LoomPixelImage? {
        guard let source = cgSpace(pixels.space), let image = makeImage(pixels, space: source) else {
            return nil
        }
        guard let target, !sameSpace(source, target) else {
            return image
        }
        var picture = LoomPictureDrawing(size: image.pixelSize, space: target)
        picture.draw(image, in: picture.bounds, quality: .none, blend: .copy)
        return picture.image() ?? image
    }

    private static func makeImage(_ pixels: AIDuckPixels, space: LoomColorSpace) -> LoomPixelImage? {
        guard let provider = CGDataProvider(data: pixels.premultipliedBGRA as CFData) else {
            return nil
        }
        return LoomPixelImage(width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels.width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
