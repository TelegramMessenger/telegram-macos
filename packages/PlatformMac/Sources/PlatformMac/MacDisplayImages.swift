import CoreGraphics
import Foundation
import PlatformServices

private enum DisplaySpace {
    static let deviceRGB = CGColorSpaceCreateDeviceRGB()
    private static let lock = NSLock()
    private static var last: (value: PlatformColorSpace, native: CGColorSpace?)?

    static func native(_ value: PlatformColorSpace) -> CGColorSpace? {
        lock.withLock {
            if let last = last, last.value == value { return last.native }
            let native = value.cgColorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            last = (value, native)
            return native
        }
    }
}

public extension MacPlatform {
    func displayImage(_ nativeImage: AnyObject, in colorSpace: PlatformColorSpace) -> AnyObject? {
        guard CFGetTypeID(nativeImage) == CGImage.typeID, let target = DisplaySpace.native(colorSpace) else { return nil }
        let image = nativeImage as! CGImage
        guard let source = image.colorSpace, source.model == .rgb, !CFEqual(source, target), image.bitsPerComponent == 8, image.width > 0, image.height > 0 else { return nil }
        if CFEqual(source, DisplaySpace.deviceRGB), target.name == CGColorSpace.sRGB { return image.copy(colorSpace: target) }
        let alpha: CGImageAlphaInfo
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: alpha = .noneSkipFirst
        default: alpha = .premultipliedFirst
        }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: (image.width * 4 + 63) & ~63,
                                      space: target, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
