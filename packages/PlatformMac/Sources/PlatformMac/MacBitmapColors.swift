import CoreGraphics
import Foundation
import PlatformServices

extension MacPlatform {
    public func averageColor(of nativeImage: AnyObject, in space: PlatformColorSpace) -> PlatformColor? {
        guard CFGetTypeID(nativeImage) == CGImage.typeID, let space = space.cgColorSpace, space.model == .rgb,
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(nativeImage as! CGImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let pixel = context.makeImage()?.dataProvider?.data as Data?, pixel.count >= 4 else { return nil }
        let components = pixel.prefix(3).map { CGFloat($0) / 255 } + [1]
        return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: components).map(PlatformColor.init)
    }

    public func drawGradient(_ colors: [PlatformColor], from start: CGPoint, to end: CGPoint, in nativeContext: AnyObject) -> Bool {
        guard CFGetTypeID(nativeContext) == CGContext.typeID else { return false }
        let context = nativeContext as! CGContext
        guard let gradient = CGGradient(colorsSpace: context.colorSpace, colors: colors.map(\.cgColor) as CFArray, locations: nil) else { return false }
        context.drawLinearGradient(gradient, start: start, end: end, options: [])
        return true
    }
}
