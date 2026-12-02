import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class GradientBackgroundTests: XCTestCase {

    // The visible gradient lives on contentView.image (the non-dimmed image); the dimmed image only ever
    // fed CloneViews, which are never created. Verify the gradient still renders after both non-animated
    // layout paths now that the dimmed image is generated lazily instead of eagerly.

    func testSizeUpdatePathRendersGradient() {
        let view = AnimatedGradientBackgroundView(colors: [.red, .blue, .green, .yellow])
        view.updateLayout(size: CGSize(width: 300, height: 400), transition: .immediate)
        XCTAssertNotNil(view.contentView.image, "size-update path should render the gradient")
    }

    func testColorInvalidationPathRendersGradient() {
        let view = AnimatedGradientBackgroundView(colors: [.red, .blue, .green, .yellow])
        view.updateLayout(size: CGSize(width: 300, height: 400), transition: .immediate)
        view.updateColors(colors: [.yellow, .purple, .orange, .cyan])
        XCTAssertNotNil(view.contentView.image, "color-invalidation path should re-render the gradient")
    }

    private func srgb(_ value: UInt32) -> NSColor {
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    private func legacyPixels(top: NSColor, bottom: NSColor, rotation: Int32?, size: CGSize) -> [UInt8] {
        return pixels(size: size) { ctx in
            let colors = [bottom.cgColor, top.cgColor]
            let gradient = CGGradient.evenlySpaced(colors)!
            ctx.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            ctx.rotate(by: CGFloat(rotation ?? 0) * CGFloat.pi / -180.0)
            ctx.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }

    private func pixels(size: CGSize, _ draw: (CGContext) -> Void) -> [UInt8] {
        let width = Int(size.width)
        let height = Int(size.height)
        var data = [UInt8](repeating: 0, count: width * height * 4)
        data.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            draw(ctx)
        }
        return data
    }

    func testBackgroundGradientViewDrawsNothingItself() {
        let view = BackgroundGradientView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        view.values = (top: srgb(0xdbddbb), bottom: srgb(0x6ba587), rotation: 45)
        XCTAssertTrue(view.layer is CAGradientLayer)
        XCTAssertTrue(view.wantsUpdateLayer)
        XCTAssertNil(view.layer?.contents)
    }

    func testBackgroundGradientViewColorsRunFromBottomToTop() {
        let view = BackgroundGradientView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        let top = srgb(0xff6a00)
        let bottom = srgb(0x3a00ff)
        view.values = (top: top, bottom: bottom, rotation: nil)
        let layer = view.layer as! CAGradientLayer
        let colors = layer.colors as! [CGColor]
        XCTAssertEqual(colors.count, 9)
        XCTAssertEqual(layer.locations?.first?.doubleValue, 0)
        XCTAssertEqual(layer.locations?.last?.doubleValue, 1)
        let space = CGColorSpaceCreateDeviceRGB()
        let first = colors.first!.components!
        let last = colors.last!.components!
        let expectedFirst = bottom.cgColor.converted(to: space, intent: .defaultIntent, options: nil)!.components!
        let expectedLast = top.cgColor.converted(to: space, intent: .defaultIntent, options: nil)!.components!
        for index in 0 ..< 4 {
            XCTAssertEqual(first[index], expectedFirst[index], accuracy: 0.0001)
            XCTAssertEqual(last[index], expectedLast[index], accuracy: 0.0001)
        }
        view.values = nil
        XCTAssertNil(layer.colors)
    }

    func testBackgroundGradientViewPointsFollowAspect() {
        let view = BackgroundGradientView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.values = (top: srgb(0xdbddbb), bottom: srgb(0x6ba587), rotation: 90)
        let layer = view.layer as! CAGradientLayer
        XCTAssertEqual(layer.startPoint.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(layer.startPoint.y, 0.5, accuracy: 0.0001)
        XCTAssertEqual(layer.endPoint.x, 0.75, accuracy: 0.0001)
        XCTAssertEqual(layer.endPoint.y, 0.5, accuracy: 0.0001)
        view.setFrameSize(NSSize(width: 400, height: 800))
        view.layout()
        XCTAssertEqual(layer.startPoint.x, -0.5, accuracy: 0.0001)
        XCTAssertEqual(layer.endPoint.x, 1.5, accuracy: 0.0001)
        view.values = (top: srgb(0xdbddbb), bottom: srgb(0x6ba587), rotation: 0)
        XCTAssertEqual(layer.startPoint.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(layer.startPoint.y, 0, accuracy: 0.0001)
        XCTAssertEqual(layer.endPoint.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(layer.endPoint.y, 1, accuracy: 0.0001)
    }

    func testBackgroundGradientViewMatchesLegacyDrawing() {
        let palettes: [(UInt32, UInt32)] = [(0xdbddbb, 0x6ba587), (0x0e1621, 0x1d2733), (0x8db8e6, 0x2c4f7a), (0xf0f0f0, 0xe8e8e8)]
        let rotations: [Int32?] = [nil, 0, 45, 90, 135, 180, 225, 270, 315, 30]
        let sizes = [CGSize(width: 200, height: 160), CGSize(width: 240, height: 70), CGSize(width: 90, height: 200)]
        var worstMean: Double = 0
        var worstMax = 0
        for palette in palettes {
            for rotation in rotations {
                for size in sizes {
                    let top = srgb(palette.0)
                    let bottom = srgb(palette.1)
                    let view = BackgroundGradientView(frame: NSRect(origin: .zero, size: size))
                    view.values = (top: top, bottom: bottom, rotation: rotation)
                    let layer = view.layer!
                    let rendered = pixels(size: size) { ctx in
                        layer.render(in: ctx)
                    }
                    let legacy = legacyPixels(top: top, bottom: bottom, rotation: rotation, size: size)
                    var total = 0
                    var maxDiff = 0
                    for index in 0 ..< rendered.count where index % 4 != 3 {
                        let diff = abs(Int(rendered[index]) - Int(legacy[index]))
                        total += diff
                        maxDiff = max(maxDiff, diff)
                    }
                    worstMean = max(worstMean, Double(total) / Double(rendered.count / 4 * 3))
                    worstMax = max(worstMax, maxDiff)
                }
            }
        }
        XCTAssertLessThanOrEqual(worstMean, 1.0)
        XCTAssertLessThanOrEqual(worstMax, 4)
    }
}
