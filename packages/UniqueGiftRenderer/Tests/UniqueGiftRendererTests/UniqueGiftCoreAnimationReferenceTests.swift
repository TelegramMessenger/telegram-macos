import XCTest
import QuartzCore
import Metal
@testable import UniqueGiftRenderer

final class UniqueGiftCoreAnimationReferenceTests: XCTestCase {
    let colors = UniqueGiftColors(centerRGB: 0x7cc06e, edgeRGB: 0x3f8a52, patternRGB: 0x1d4a26)
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private func color(_ rgb: UInt32, alpha: CGFloat = 1.0) -> CGColor {
        let parts = UniqueGiftBackgroundRenderer.components(rgb)
        return CGColor(srgbRed: CGFloat(parts.x), green: CGFloat(parts.y), blue: CGFloat(parts.z), alpha: alpha)
    }

    private func image(_ pixels: UniqueGiftPixels) throws -> CGImage {
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return try XCTUnwrap(CGImage(width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels.bytesPerRow, space: sRGB, bitmapInfo: info,
                                     provider: XCTUnwrap(CGDataProvider(data: Data(pixels.bgra) as CFData)), decode: nil, shouldInterpolate: true, intent: .defaultIntent))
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
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue as String: queue, kCARendererColorSpace as String: sRGB])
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
        let glyph = makeCircleGlyph()
        let reference = try renderWithCoreAnimation(makeIOSLayerTree(geometry: geometry, glyph: image(glyph.whitePixels)), size: geometry.size, scale: scale)
        let ours = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: glyph, scale: scale)!)
        XCTAssertEqual(ours.width, reference.width)
        XCTAssertEqual(ours.height, reference.height)
        var total = 0
        var over4 = 0
        for index in 0 ..< min(ours.bytes.count, reference.bytes.count) where index % 4 != 3 {
            let difference = abs(Int(ours.bytes[index]) - Int(reference.bytes[index]))
            total += difference
            if difference > 4 {
                over4 += 1
            }
        }
        let mean = Double(total) / Double(ours.bytes.count / 4 * 3)
        XCTAssertLessThanOrEqual(mean, 1.0, name)
        XCTAssertLessThanOrEqual(Double(over4) / Double(ours.bytes.count / 4 * 3), 0.02 / Double(scale), name)
    }

    func testRendererMatchesTheIOSLayerTree() throws {
        for scale in [1.0, 2.0] as [CGFloat] {
            try compare(geometry: .item(size: CGSize(width: 110.0, height: 154.0), giftCenterY: 60.0, cornerRadius: 0.0), scale: scale, name: "option cell 110x154")
            try compare(geometry: .item(size: CGSize(width: 114.0, height: 114.0), giftCenterY: 57.0, cornerRadius: 0.0), scale: scale, name: "profile cell 114x114")
            try compare(geometry: .header(size: CGSize(width: 390.0, height: 240.0)), scale: scale, name: "header 390x240")
            try compare(geometry: .item(size: CGSize(width: 60.0, height: 60.0), giftCenterY: 30.0, cornerRadius: 0.0), scale: scale, name: "tile 60x60")
        }
    }
}
