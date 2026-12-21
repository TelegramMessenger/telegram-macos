import Foundation
import CoreGraphics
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
        guard let source = image.colorSpace, source.model == .rgb, !CFEqual(source, target), image.bitsPerComponent == 8, image.width > 0, image.height > 0 else {
            return image
        }
        if CFEqual(source, deviceRGB), target.name == CGColorSpace.sRGB {
            return image.copy(colorSpace: target) ?? image
        }
        let alpha: CGImageAlphaInfo
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            alpha = .noneSkipFirst
        default:
            alpha = .premultipliedFirst
        }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: (image.width * 4 + 63) & ~63, space: target, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return image
        }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }
}
