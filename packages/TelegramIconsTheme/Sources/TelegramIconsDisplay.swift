import AppKit
import SwiftSignalKit

public enum TelegramIconsDisplay {
    private static let colorSpace = Atomic<CGColorSpace?>(value: nil)
    private static let deviceRGB = CGColorSpaceCreateDeviceRGB()

    public static func setColorSpace(_ value: CGColorSpace?) {
        let rgb = value.flatMap { $0.model == .rgb ? $0 : nil }
        _ = colorSpace.swap(rgb)
    }

    public static func prepare(_ image: CGImage) -> CGImage {
        guard let target = colorSpace.with({ $0 }) else {
            return image
        }
        return convert(image, to: target)
    }

    public static func prepare(_ value: (CGImage, NSEdgeInsets)) -> (CGImage, NSEdgeInsets) {
        return (prepare(value.0), value.1)
    }

    static func convert(_ image: CGImage, to target: CGColorSpace) -> CGImage {
        guard let source = image.colorSpace, source.model == .rgb, !CFEqual(source, target), image.bitsPerComponent == 8, image.width > 0, image.height > 0 else {
            return image
        }
        if CFEqual(source, deviceRGB), target.name == CGColorSpace.sRGB {
            return image.copy(colorSpace: target) ?? image
        }
        let opaque: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            opaque = true
        default:
            opaque = false
        }
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: (image.width * 4 + 63) & ~63, space: target, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return image
        }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }
}
