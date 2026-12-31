import XCTest
import QuartzCore
import Metal
import TelegramRust

private struct Rings {
    let first: CGFloat, step: CGFloat, glyphs: [CGFloat]

    static let regular = Rings(first: 1, step: 28, glyphs: [24, 18, 24, 19, 25, 22, 20, 20, 20, 25, 19, 18, 18, 18, 20, 18, 22, 18, 22, 24, 21, 18, 22, 23, 20, 18, 23, 20, 19, 22])
    static let compact = Rings(first: 0.6, step: 16.8, glyphs: [20, 15, 20, 16, 20, 18, 17, 16, 17, 20, 15, 15, 15, 15, 16, 15, 18, 15, 18, 20, 17, 15, 18, 19, 17, 15, 19, 16, 16, 18])
    static let small = Rings(first: 0.35, step: 8.4, glyphs: [9, 7, 9, 7, 10, 9, 8, 8, 8, 10, 7, 7, 7, 7, 8, 7, 9, 7, 9, 9, 8, 7, 8, 9, 8, 7, 9, 8, 7, 9])
}

private struct Gift {
    let name: String, kind: Character, values: [Double], size: CGSize, center: CGPoint, gradient: CGRect, height: CGFloat, rings: Rings
    var avatarSize: CGFloat = 100

    static let all = [
        Gift(name: "option cell 110x154", kind: "i", values: [60, 0], size: CGSize(width: 110, height: 154), center: CGPoint(x: 55, y: 60), gradient: CGRect(x: -22, y: 0, width: 154, height: 154), height: 154, rings: .compact),
        Gift(name: "profile cell 114x114", kind: "i", values: [57, 0], size: CGSize(width: 114, height: 114), center: CGPoint(x: 57, y: 57), gradient: CGRect(x: 0, y: 0, width: 114, height: 114), height: 114, rings: .compact),
        Gift(name: "header 390x240", kind: "h", values: [104], size: CGSize(width: 390, height: 240), center: CGPoint(x: 195, y: 104), gradient: CGRect(x: 45, y: 0, width: 300, height: 300), height: 300, rings: .regular),
        Gift(name: "tile 60x60", kind: "i", values: [30, 0], size: CGSize(width: 60, height: 60), center: CGPoint(x: 30, y: 30), gradient: CGRect(x: 0, y: 0, width: 60, height: 60), height: 60, rings: .small),
        Gift(name: "profile 300x240", kind: "p", values: [150, 90, 90, 240, 0.5, 0.375], size: CGSize(width: 300, height: 240), center: CGPoint(x: 150, y: 90), gradient: CGRect(x: 0, y: 0, width: 300, height: 240), height: 240, rings: .regular, avatarSize: 90),
    ]

    var tint: CGRect { CGRect(x: center.x - 190, y: center.y - height / 2, width: 380, height: height) }

    var glyphs: [CGRect] {
        rings.glyphs.enumerated().map { index, side in
            let row = index / 6, distance = (avatarSize / 2 + 22) * rings.first + CGFloat(row) * rings.step
            let angle = (CGFloat(index % 6) * 60 + (row % 2 == 0 ? 0 : 30) - 90) * .pi / 180
            return CGRect(x: center.x + cos(angle) * distance - side / 2, y: center.y + sin(angle) * distance - side / 2, width: side, height: side)
        }
    }
}

final class GiftCoreAnimationReferenceTests: XCTestCase {
    private let colors: (center: SIMD3<Double>, edge: SIMD3<Double>, pattern: SIMD3<Double>) = (SIMD3(0x7c, 0xc0, 0x6e) / 255, SIMD3(0x3f, 0x8a, 0x52) / 255, SIMD3(0x1d, 0x4a, 0x26) / 255)

    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private func color(_ rgb: SIMD3<Double>, alpha: CGFloat = 1.0) -> CGColor {
        CGColor(colorSpace: colorSpace, components: [CGFloat(rgb.x), CGFloat(rgb.y), CGFloat(rgb.z), alpha])!
    }

    private func makeCircleGlyph() throws -> (image: CGImage, alpha: [UInt8]) {
        let size = 96
        let context = try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color(SIMD3(repeating: 1)))
        context.fillEllipse(in: CGRect(x: 8, y: 8, width: size - 16, height: size - 16))
        let image = try XCTUnwrap(context.makeImage())
        let pixels = try XCTUnwrap(image.dataProvider?.data as Data?)
        return (image, stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] })
    }

    private func makeIOSLayerTree(gift: Gift, glyph: CGImage) -> CALayer {
        let root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(origin: .zero, size: gift.size)
        root.masksToBounds = true
        root.backgroundColor = color(colors.edge)

        let gradient = CAGradientLayer()
        gradient.type = .radial
        gradient.frame = gift.gradient
        gradient.startPoint = CGPoint(x: 0.5, y: gift.center.y / gift.gradient.height)
        gradient.endPoint = CGPoint(x: 1.0, y: 1.0)
        gradient.colors = [color(colors.center), color(colors.edge)]
        root.addSublayer(gradient)

        let tint = CAGradientLayer()
        tint.type = .radial
        tint.startPoint = CGPoint(x: 0.5, y: 0.5)
        tint.endPoint = CGPoint(x: 1.0, y: 1.0)
        tint.frame = gift.tint
        tint.colors = [color(colors.pattern, alpha: 0.6), color(colors.pattern, alpha: 0.0)]
        let mask = CALayer()
        mask.frame = tint.bounds
        for frame in gift.glyphs {
            let itemLayer = CALayer()
            itemLayer.contents = glyph
            itemLayer.frame = frame.offsetBy(dx: -tint.frame.minX, dy: -tint.frame.minY)
            itemLayer.setValue(CGColor(gray: 0.0, alpha: 0.8), forKey: "contentsMultiplyColor")
            mask.addSublayer(itemLayer)
        }
        tint.mask = mask
        root.addSublayer(tint)
        return root
    }

    private func renderWithCoreAnimation(_ layer: CALayer, size: CGSize, scale: CGFloat) throws -> [UInt8] {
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
        return bgra
    }

    private func renderOurs(_ gift: Gift, glyph: [UInt8], scale: CGFloat) -> [UInt8] {
        let stops = (0 ... 16).map { colors.center + (colors.edge - colors.center) * (Double($0) / 16) }
        let tones = ([colors.edge] + stops + [colors.pattern]).flatMap { [$0.x, $0.y, $0.z] }
        var input: [UInt8] = []
        for word in [7, UInt64(gift.kind.asciiValue!)] + (gift.values + [Double(gift.size.width), Double(gift.size.height), Double(scale)] + tones).map(\.bitPattern) + [96, 96] { input.append(littleEndian: word) }
        input += glyph
        let width = Int(gift.size.width * scale), height = Int(gift.size.height * scale), row = (width * 4 + 63) & ~63
        var pixels = [UInt8](repeating: 0, count: row * height)
        XCTAssertEqual(telegram_gift_background_render(0, input, input.count, &pixels, pixels.count), TELEGRAM_RUST_DONE)
        return (0 ..< height).flatMap { pixels[$0 * row ..< $0 * row + width * 4] }
    }

    func testTheRendererMatchesTheIOSLayerTree() throws {
        let glyph = try makeCircleGlyph()
        for scale in [1.0, 2.0] as [CGFloat] {
            for gift in Gift.all {
                let reference = try renderWithCoreAnimation(makeIOSLayerTree(gift: gift, glyph: glyph.image), size: gift.size, scale: scale)
                let ours = renderOurs(gift, glyph: glyph.alpha, scale: scale)
                XCTAssertEqual(ours.count, reference.count)
                let differences = zip(ours, reference).enumerated().filter { $0.offset % 4 != 3 }.map { abs(Int($0.element.0) - Int($0.element.1)) }
                XCTAssertLessThanOrEqual(Double(differences.reduce(0, +)) / Double(differences.count), 1.0, gift.name)
                XCTAssertLessThanOrEqual(Double(differences.filter { $0 > 4 }.count) / Double(differences.count), 0.02 / Double(scale), gift.name)
            }
        }
    }
}
