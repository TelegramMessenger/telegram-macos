import XCTest
import GiftBackgroundTestSupport
import QuartzCore
import Metal
@testable import UniqueGiftRenderer

final class GiftCoreAnimationReferenceTests: XCTestCase {
    let colors = UniqueGiftColors(centerRGB: 0x7cc06e, edgeRGB: 0x3f8a52, patternRGB: 0x1d4a26)

    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private func color(_ rgb: UInt32, alpha: CGFloat = 1.0) -> CGColor {
        let (red, green, blue) = channels(rgb)
        return CGColor(colorSpace: colorSpace, components: [CGFloat(red) / 255.0, CGFloat(green) / 255.0, CGFloat(blue) / 255.0, alpha])!
    }

    private func makeCircleGlyph() throws -> (image: CGImage, mask: UniqueGiftGlyphMask) {
        let size = UniqueGiftBackgroundRenderer.glyphPixelSize
        let context = try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color(0xffffff))
        context.fillEllipse(in: CGRect(x: 8, y: 8, width: size - 16, height: size - 16))
        let image = try XCTUnwrap(context.makeImage())
        let pixels = try XCTUnwrap(image.dataProvider?.data as Data?)
        return (image, try XCTUnwrap(UniqueGiftGlyphMask(width: size, height: size, premultipliedRGBA: pixels)))
    }

    private func makeIOSLayerTree(geometry: UniqueGiftBackgroundGeometry, glyph: CGImage) -> CALayer {
        let root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(origin: .zero, size: geometry.size)
        root.masksToBounds = true
        root.backgroundColor = color(colors.edge)

        let gradient = CAGradientLayer()
        gradient.type = .radial
        let gradientFrame = geometry.gradientFrame
        gradient.frame = gradientFrame
        gradient.startPoint = CGPoint(x: 0.5, y: geometry.patternCenter.y / gradientFrame.height)
        gradient.endPoint = CGPoint(x: 1.0, y: 1.0)
        gradient.colors = [color(colors.center), color(colors.edge)]
        root.addSublayer(gradient)

        let tint = CAGradientLayer()
        tint.type = .radial
        tint.startPoint = CGPoint(x: 0.5, y: 0.5)
        tint.endPoint = CGPoint(x: 1.0, y: 1.0)
        tint.frame = geometry.patternTintFrame
        tint.colors = [color(colors.pattern, alpha: 0.6), color(colors.pattern, alpha: 0.0)]
        let mask = CALayer()
        mask.frame = tint.bounds
        for item in geometry.patternItems() {
            let itemLayer = CALayer()
            itemLayer.contents = glyph
            itemLayer.frame = item.frame.offsetBy(dx: -tint.frame.minX, dy: -tint.frame.minY)
            itemLayer.setValue(CGColor(gray: 0.0, alpha: 0.8), forKey: "contentsMultiplyColor")
            mask.addSublayer(itemLayer)
        }
        tint.mask = mask
        root.addSublayer(tint)
        return root
    }

    private func renderWithCoreAnimation(_ layer: CALayer, size: CGSize, scale: CGFloat) throws -> Bitmap {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw XCTSkip("no Metal device")
        }
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let texture = device.makeTexture(descriptor: descriptor)!
        let top = CALayer()
        top.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        top.isGeometryFlipped = true
        layer.anchorPoint = .zero
        layer.position = .zero
        layer.transform = CATransform3DMakeScale(scale, scale, 1.0)
        top.addSublayer(layer)
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue as String: queue, kCARendererColorSpace as String: colorSpace])
        renderer.layer = top
        renderer.bounds = top.bounds
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        let bytesPerRow = width * 4
        let stagingDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        stagingDescriptor.storageMode = .managed
        let staging = device.makeTexture(descriptor: stagingDescriptor)!
        let commandBuffer = queue.makeCommandBuffer()!
        let blit = commandBuffer.makeBlitCommandEncoder()!
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: width, height: height, depth: 1), to: staging, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.synchronize(resource: staging)
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        renderer.layer = nil
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * height)
        staging.getBytes(&bgra, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        var rgba = [UInt8](repeating: 0, count: bgra.count)
        for index in stride(from: 0, to: bgra.count, by: 4) {
            rgba[index] = bgra[index + 2]
            rgba[index + 1] = bgra[index + 1]
            rgba[index + 2] = bgra[index]
            rgba[index + 3] = bgra[index + 3]
        }
        return Bitmap(width: width, height: height, bytes: rgba)
    }

    private func compare(geometry: UniqueGiftBackgroundGeometry, scale: CGFloat, name: String) throws {
        let glyph = try makeCircleGlyph()
        let reference = try renderWithCoreAnimation(makeIOSLayerTree(geometry: geometry, glyph: glyph.image), size: geometry.size, scale: scale)
        let ours = Bitmap(try XCTUnwrap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: glyph.mask, scale: scale)))
        XCTAssertEqual([ours.width, ours.height], [reference.width, reference.height])
        let differences = zip(ours.bytes, reference.bytes).enumerated().filter { $0.offset % 4 != 3 }.map { abs(Int($0.element.0) - Int($0.element.1)) }
        XCTAssertLessThanOrEqual(Double(differences.reduce(0, +)) / Double(differences.count), 1.0, name)
        XCTAssertLessThanOrEqual(Double(differences.filter { $0 > 4 }.count) / Double(differences.count), 0.02 / Double(scale), name)
    }

    func testTheRendererMatchesTheIOSLayerTree() throws {
        for scale in [1.0, 2.0] as [CGFloat] {
            try compare(geometry: .item(size: CGSize(width: 110.0, height: 154.0), giftCenterY: 60.0, cornerRadius: 0.0), scale: scale, name: "option cell 110x154")
            try compare(geometry: .item(size: CGSize(width: 114.0, height: 114.0), giftCenterY: 57.0, cornerRadius: 0.0), scale: scale, name: "profile cell 114x114")
            try compare(geometry: .header(size: CGSize(width: 390.0, height: 240.0)), scale: scale, name: "header 390x240")
            try compare(geometry: .item(size: CGSize(width: 60.0, height: 60.0), giftCenterY: 30.0, cornerRadius: 0.0), scale: scale, name: "tile 60x60")
            try compare(geometry: .profile(size: CGSize(width: 300.0, height: 240.0), avatarCenter: CGPoint(x: 150.0, y: 90.0), avatarSize: 90.0, defaultHeight: 240.0, gradientCenter: CGPoint(x: 0.5, y: 0.375)), scale: scale, name: "profile 300x240")
        }
    }
}
