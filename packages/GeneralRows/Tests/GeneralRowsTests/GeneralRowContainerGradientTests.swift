import XCTest
import AppKit
import TGUIKit
import TelegramTheme
@testable import GeneralRows

private final class LegacyGradientContainer: Control {
    var gradient: CGGradient?
    let maskLayer = CAShapeLayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.mask = maskLayer
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ layer: CALayer, in context: CGContext) {
        if let gradient {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: bounds.height), options: [])
            if controlState == .Highlight, isEnabled {
                context.setFillColor(NSColor.white.withAlphaComponent(0.1).cgColor)
                context.fill(bounds)
            }
        }
        super.draw(layer, in: context)
    }
}

private final class MarkDrawer: ViewDisplayDelegate {
    func draw(_ layer: CALayer, in ctx: CGContext) {
        ctx.setFillColor(NSColor(srgbRed: 0.1, green: 0.8, blue: 0.2, alpha: 1).cgColor)
        ctx.fill(NSMakeRect(20, 20, 120, 24))
    }
}

final class GeneralRowContainerGradientTests: XCTestCase {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private let size = NSMakeSize(674, 91)

    private var colors: [CGColor] {
        return (0 ..< 8).map { index in
            let t = CGFloat(index) / 7
            return NSColor(srgbRed: 0.42 + 0.3 * t, green: 0.24 + 0.1 * t, blue: 0.62 - 0.25 * t, alpha: 1).cgColor
        }
    }

    private func capture(_ build: (NSView) -> Void) throws -> NSBitmapImageRep {
        let address = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let captureWindow = unsafeBitCast(address, to: Capture.self)
        let window = NSWindow(contentRect: NSMakeRect(200, 200, size.width + 40, size.height + 40), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = View(frame: NSMakeRect(0, 0, size.width + 40, size.height + 40))
        root.backgroundColor = .white
        window.contentView = root
        build(root)
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }
        var previous: Data?
        let deadline = Date(timeIntervalSinceNow: 3)
        while Date() < deadline {
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
            guard let image = captureWindow(.null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(window.windowNumber), CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue)?.takeRetainedValue() else {
                throw XCTSkip("WindowServer did not provide an image of the test window")
            }
            let bitmap = NSBitmapImageRep(cgImage: image)
            if let data = bitmap.tiffRepresentation, data == previous {
                return bitmap
            }
            previous = bitmap.tiffRepresentation
        }
        throw XCTSkip("Test window did not settle")
    }

    private func mask(for size: NSSize) -> CGPath {
        let radius = min(size.height / 2, 20)
        return CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private func renderNew(highlighted: Bool, content: Bool) throws -> NSBitmapImageRep {
        let drawer = MarkDrawer()
        return try capture { root in
            let container = GeneralRowContainerView(frame: NSMakeRect(20, 20, size.width, size.height))
            container.backgroundColor = .clear
            container.setCorners([.topLeft, .topRight, .bottomLeft, .bottomRight])
            container.setBackgroundGradient(colors)
            if content {
                container.displayDelegate = drawer
            }
            if highlighted {
                container.controlState = .Highlight
            }
            root.addSubview(container)
        }
    }

    private func renderLegacy(highlighted: Bool, content: Bool) throws -> NSBitmapImageRep {
        let drawer = MarkDrawer()
        return try capture { root in
            let container = LegacyGradientContainer(frame: NSMakeRect(20, 20, size.width, size.height))
            container.backgroundColor = .clear
            container.maskLayer.path = mask(for: size)
            container.gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)
            if content {
                container.displayDelegate = drawer
            }
            if highlighted {
                container.controlState = .Highlight
            }
            root.addSubview(container)
        }
    }

    private func compare(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, name: String) -> (mean: Double, max: Int, differing: Int) {
        XCTAssertEqual(a.pixelsWide, b.pixelsWide)
        XCTAssertEqual(a.pixelsHigh, b.pixelsHigh)
        let width = min(a.pixelsWide, b.pixelsWide), height = min(a.pixelsHigh, b.pixelsHigh)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func bytes(_ rep: NSBitmapImageRep) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: width * height * 4)
            let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh))
            return data
        }
        let left = bytes(a), right = bytes(b)
        var total = 0, maxDiff = 0, differing = 0
        var box = (minX: Int.max, minY: Int.max, maxX: -1, maxY: -1)
        for index in stride(from: 0, to: left.count, by: 4) {
            var pixel = 0
            for channel in 0 ..< 3 {
                let diff = abs(Int(left[index + channel]) - Int(right[index + channel]))
                total += diff
                pixel = max(pixel, diff)
            }
            maxDiff = max(maxDiff, pixel)
            if pixel > 2 {
                let x = (index / 4) % width, y = (index / 4) / width
                box = (min(box.minX, x), min(box.minY, y), max(box.maxX, x), max(box.maxY, y))
            }
            if pixel > 0 {
                differing += 1
            }
        }
        let mean = Double(total) / Double(width * height * 3)
        print("GeneralRowContainerGradient \(name): \(width)x\(height) mean=\(String(format: "%.4f", mean)) max=\(maxDiff) differing=\(differing) over2=\(box)")
        return (mean, maxDiff, differing)
    }

    func testGradientLayerMatchesLegacyDrawnGradient() throws {
        let result = compare(try renderNew(highlighted: false, content: false), try renderLegacy(highlighted: false, content: false), name: "plain")
        XCTAssertLessThanOrEqual(result.mean, 1)
    }

    func testHighlightedGradientMatchesLegacy() throws {
        let result = compare(try renderNew(highlighted: true, content: false), try renderLegacy(highlighted: true, content: false), name: "highlight")
        XCTAssertLessThanOrEqual(result.mean, 1)
    }

    func testDrawnContentStaysAboveGradient() throws {
        let result = compare(try renderNew(highlighted: false, content: true), try renderLegacy(highlighted: false, content: true), name: "content")
        XCTAssertLessThanOrEqual(result.mean, 1)
        XCTAssertLessThanOrEqual(result.max, 8)
    }

    func testContainerWithoutDrawingNeedsNoBackingStore() {
        let container = GeneralRowContainerView(frame: NSMakeRect(0, 0, size.width, size.height))
        container.setBackgroundGradient(colors)
        XCTAssertTrue(container.wantsUpdateLayer)
        let drawer = MarkDrawer()
        container.displayDelegate = drawer
        XCTAssertFalse(container.wantsUpdateLayer)
    }

    func testGradientLayersFollowStateAndSize() {
        let container = GeneralRowContainerView(frame: NSMakeRect(0, 0, size.width, size.height))
        container.setBackgroundGradient(colors)
        let gradient = container.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first
        XCTAssertNotNil(gradient)
        XCTAssertEqual(gradient?.zPosition, -1)
        XCTAssertEqual(gradient?.frame, container.bounds)
        container.controlState = .Highlight
        XCTAssertEqual(container.layer?.sublayers?.filter { $0.zPosition == -1 }.count, 2)
        container.controlState = .Normal
        XCTAssertEqual(container.layer?.sublayers?.filter { $0.zPosition == -1 }.count, 1)
        container.setFrameSize(NSMakeSize(500, 120))
        XCTAssertEqual(gradient?.frame, NSMakeRect(0, 0, 500, 120))
        container.setBackgroundGradient(nil)
        XCTAssertEqual(container.layer?.sublayers?.filter { $0.zPosition == -1 }.count ?? 0, 0)
    }
}
