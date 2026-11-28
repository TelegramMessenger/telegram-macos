import XCTest
import AppKit
import SwiftSignalKit
import Metal
@testable import TGUIKit

private func rgba(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    data.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return data
}

private func compare(_ a: [UInt8], _ b: [UInt8]) -> (maxDiff: Int, differing: Int) {
    var maxDiff = 0
    var differing = 0
    for index in stride(from: 0, to: min(a.count, b.count), by: 4) {
        var pixelDiff = 0
        for channel in 0 ..< 4 {
            pixelDiff = max(pixelDiff, abs(Int(a[index + channel]) - Int(b[index + channel])))
        }
        if pixelDiff > 0 {
            differing += 1
        }
        maxDiff = max(maxDiff, pixelDiff)
    }
    return (maxDiff, differing)
}

private func coreAnimationDirty() -> Double {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/footprint")
    process.arguments = ["-p", "\(getpid())"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()
    try? process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(data: data, encoding: .utf8) ?? ""
    var total = 0.0
    for line in text.split(separator: "\n") where line.contains("CoreAnimation") || line.contains("IOSurface") || line.contains("IOAccelerator") {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, let value = Double(parts[0]) else { continue }
        let unit = parts[1]
        let scale: Double = unit == "GB" ? 1024 * 1024 * 1024 : unit == "MB" ? 1024 * 1024 : unit == "KB" ? 1024 : 1
        total += value * scale
    }
    return total / 1048576
}

private func physFootprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return Double(info.phys_footprint) / 1048576
}

final class DisplaySpaceLab: XCTestCase {
    private var window: NSWindow!
    private var host: NSView!

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        window = NSWindow(contentRect: NSMakeRect(80, 80, 640, 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .floating
        host = NSView(frame: NSMakeRect(0, 0, 640, 900))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1).cgColor
        window.contentView = host
        window.orderFrontRegardless()
        pump(0.3)
    }

    override func tearDown() {
        setDisplayColorSpace(nil)
        window.orderOut(nil)
        window.contentView = nil
        window = nil
        host = nil
        super.tearDown()
    }

    private func pump(_ seconds: TimeInterval) {
        CATransaction.flush()
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private var displaySpace: CGColorSpace {
        return window.screen!.colorSpace!.cgColorSpace!
    }

    private func shownCapture(_ image: CGImage, size: CGSize, maskOver color: NSColor? = nil) -> CGImage {
        let scale: CGFloat = 2
        let bounds = CGRect(origin: .zero, size: CGSize(width: size.width + 20, height: size.height + 20))
        let width = Int(bounds.width * scale)
        let height = Int(bounds.height * scale)
        let device = MTLCreateSystemDefaultDevice()!
        let queue = device.makeCommandQueue()!
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .managed
        let texture = device.makeTexture(descriptor: descriptor)!
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: CGSize(width: width, height: height))
        root.backgroundColor = NSColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1).cgColor
        let layer = CALayer()
        layer.frame = CGRect(x: 10 * scale, y: 10 * scale, width: size.width * scale, height: size.height * scale)
        if let color {
            layer.backgroundColor = color.cgColor
            let mask = CALayer()
            mask.frame = layer.bounds
            mask.contents = image
            layer.mask = mask
        } else {
            layer.contents = image
        }
        root.addSublayer(layer)
        CATransaction.flush()
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: displaySpace, kCARendererMetalCommandQueue: queue])
        renderer.layer = root
        renderer.bounds = root.frame
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(root.frame)
        renderer.render()
        renderer.endFrame()
        let buffer = queue.makeCommandBuffer()!
        let blit = buffer.makeBlitCommandEncoder()!
        blit.synchronize(resource: texture)
        blit.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        var halfs = [UInt16](repeating: 0, count: width * height * 4)
        halfs.withUnsafeMutableBytes { raw in
            texture.getBytes(raw.baseAddress!, bytesPerRow: width * 8, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        let provider = CGDataProvider(data: Data(bytes: halfs, count: halfs.count * 2) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: width * 8, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    private func rawHalfs(_ image: CGImage) -> [UInt8] {
        return [UInt8](image.dataProvider!.data! as Data)
    }

    private func check(_ name: String, size: CGSize, maskOver color: NSColor? = nil, make: () -> CGImage?) {
        setDisplayColorSpace(nil)
        let old = make()!
        setDisplayColorSpace(displaySpace)
        let new = make()!
        setDisplayColorSpace(nil)
        XCTAssertEqual(old.colorSpace?.model, .rgb)
        let converted = new.colorSpace.map { CFEqual($0, displaySpace) } ?? false
        let oldCapture = shownCapture(old, size: size, maskOver: color)
        let newCapture = shownCapture(new, size: size, maskOver: color)
        let result = compare(rawHalfs(oldCapture), rawHalfs(newCapture))
        print("[lab] \(name): old \(old.colorSpace?.name ?? "nil" as CFString), new \(new.colorSpace?.name ?? "nil" as CFString) (display space: \(converted)); CARenderer \(oldCapture.width)x\(oldCapture.height) half-float in the display space: max diff \(result.maxDiff), differing pixels \(result.differing)")
        XCTAssertTrue(converted, name)
        XCTAssertEqual(result.maxDiff, 0, name)
    }

    func testFlippedTwinDrawsTheSameWayWithoutAConversion() {
        setDisplayColorSpace(nil)
        let draw: (CGSize, CGContext) -> Void = { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            context.setFillColor(NSColor.red.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: size.width / 3, height: size.height / 4))
            context.setFillColor(NSColor.blue.cgColor)
            context.fillEllipse(in: CGRect(x: size.width / 2, y: size.height / 2, width: size.width / 3, height: size.height / 3))
        }
        let a = generateImage(CGSize(width: 40, height: 30), rotatedContext: draw)!
        let b = generateDisplayImage(CGSize(width: 40, height: 30), rotatedContext: draw)!
        XCTAssertEqual(rgba(a), rgba(b))
    }

    func testCaptureDetectsAOneLevelChangeAndAFlip() {
        let size = CGSize(width: 50, height: 50)
        let draw: (CGFloat) -> (CGSize, CGContext) -> Void = { blue in
            return { size, context in
                context.setFillColor(NSColor(red: 0.5, green: 0.5, blue: blue, alpha: 1).cgColor)
                context.fill(CGRect(origin: .zero, size: size))
                context.setFillColor(NSColor.black.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
            }
        }
        let base = shownCapture(generateImage(size, rotatedContext: draw(0.5))!, size: size)
        let shifted = shownCapture(generateImage(size, rotatedContext: draw(0.5 + 1.0 / 255.0))!, size: size)
        let flipped = shownCapture(generateImage(size, contextGenerator: draw(0.5))!, size: size)
        let levelChange = compare(rawHalfs(base), rawHalfs(shifted))
        let flip = compare(rawHalfs(base), rawHalfs(flipped))
        print("[lab] control: one-level color change -> max diff \(levelChange.maxDiff), \(levelChange.differing) px; flipped drawing -> \(flip.differing) px")
        XCTAssertGreaterThan(levelChange.differing, 0)
        XCTAssertGreaterThan(flip.differing, 0)
    }

    func testLetterAvatar() {
        check("letter avatar 50pt", size: CGSize(width: 50, height: 50)) {
            var result: CGImage?
            _ = generateEmptyPhoto(NSMakeSize(50, 50), type: .peer(colors: (top: NSColor(red: 1, green: 0.52, blue: 0.4, alpha: 1), bottom: NSColor(red: 0.96, green: 0.3, blue: 0.36, alpha: 1)), letter: ["A", "B"], font: .systemFont(ofSize: 17, weight: .medium), cornerRadius: nil), bubble: false).start(next: { result = $0 })
            return result
        }
    }

    func testSearchShimmerForeground() {
        let size = CGSize(width: 290, height: 424)
        check("search shimmer 290x424", size: size) {
            generateDisplayOrPlain(size) { size, context in
                context.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
                context.setBlendMode(.copy)
                context.fill(CGRect(origin: CGPoint(), size: size))
                context.setFillColor(NSColor.clear.cgColor)
                for row in 0 ..< 6 {
                    let y = CGFloat(row) * 70 + 10
                    context.fillEllipse(in: CGRect(x: 10, y: y, width: 48, height: 48))
                    context.addPath(CGPath(roundedRect: CGRect(x: 70, y: y + 8, width: 150, height: 12), cornerWidth: 6, cornerHeight: 6, transform: nil))
                    context.fillPath()
                    context.addPath(CGPath(roundedRect: CGRect(x: 70, y: y + 30, width: 90, height: 10), cornerWidth: 5, cornerHeight: 5, transform: nil))
                    context.fillPath()
                }
            }
        }
    }

    func testStoryRing() {
        let size = CGSize(width: 50, height: 50)
        check("story ring 50pt", size: size) {
            generateDisplayOrPlain(size) { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                let colors = [NSColor(red: 0.2, green: 0.8, blue: 0.3, alpha: 1).cgColor, NSColor(red: 0.1, green: 0.5, blue: 0.95, alpha: 1).cgColor] as CFArray
                let gradient = CGGradient(colorsSpace: deviceColorSpace, colors: colors, locations: [0, 1])!
                for segment in 0 ..< 3 {
                    let start = -CGFloat.pi / 2 + CGFloat(segment) * 2 * .pi / 3 + 0.1
                    let path = CGMutablePath()
                    path.addArc(center: CGPoint(x: size.width / 2, y: size.height / 2), radius: size.width / 2 - 2, startAngle: start, endAngle: start + 2 * .pi / 3 - 0.2, clockwise: false)
                    context.saveGState()
                    context.addPath(path.copy(strokingWithWidth: 2.33, lineCap: .round, lineJoin: .round, miterLimit: 10))
                    context.clip()
                    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [])
                    context.restoreGState()
                }
                context.setFillColor(NSColor(white: 0.85, alpha: 1).cgColor)
                context.fill(CGRect(x: 0, y: 0, width: 6, height: 6))
            }
        }
    }

    func testThemeThumb() {
        let size = CGSize(width: 132, height: 86)
        check("theme thumb 132x86", size: size) {
            generateDisplayOrPlain(size) { size, context in
                context.setFillColor(NSColor(red: 0.88, green: 0.93, blue: 0.86, alpha: 1).cgColor)
                context.fill(CGRect(origin: .zero, size: size))
                let bubble = generateImage(NSMakeSize(80, 38), rotatedContext: { size, ctx in
                    ctx.clear(CGRect(origin: .zero, size: size))
                    ctx.setFillColor(NSColor(red: 0.85, green: 0.97, blue: 0.75, alpha: 1).cgColor)
                    ctx.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: 12, cornerHeight: 12, transform: nil))
                    ctx.fillPath()
                    ctx.setFillColor(NSColor(red: 0.3, green: 0.6, blue: 0.3, alpha: 1).cgColor)
                    ctx.fill(CGRect(x: 8, y: 8, width: 50, height: 6))
                })!
                context.draw(bubble, in: CGRect(x: size.width - 88, y: 10, width: 80, height: 38))
                context.setFillColor(NSColor.white.cgColor)
                context.fill(CGRect(x: 6, y: 52, width: 54, height: 24))
            }
        }
    }

    func testBubbleMask() {
        let size = CGSize(width: 38, height: 32)
        check("bubble mask 38x32 as layer.mask", size: size, maskOver: NSColor(red: 0.2, green: 0.55, blue: 0.95, alpha: 1)) {
            let form = generateImage(size, contextGenerator: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.setFillColor(NSColor.black.cgColor)
                context.addPath(CGPath(roundedRect: CGRect(x: 6, y: 0, width: 32, height: 32), cornerWidth: 16, cornerHeight: 16, transform: nil))
                context.fillPath()
                context.fill(CGRect(x: 0, y: 0, width: 14, height: 8))
            })!
            return generateDisplayOrPlainFlat(size) { size, context in
                let bounds = CGRect(origin: .zero, size: size)
                context.clear(bounds)
                context.saveGState()
                context.clip(to: bounds, mask: form)
                context.setFillColor(NSColor.black.cgColor)
                context.fill(bounds)
                context.restoreGState()
            }
        }
    }

    func testCoreAnimationCopies() {
        let display = displaySpace
        func images(_ convert: Bool) -> [CGImage] {
            setDisplayColorSpace(convert ? display : nil)
            defer { setDisplayColorSpace(nil) }
            var result: [CGImage] = []
            for index in 0 ..< 17 {
                var image: CGImage?
                _ = generateEmptyPhoto(NSMakeSize(50, 50), type: .peer(colors: (top: NSColor(red: 1, green: 0.5, blue: CGFloat(index) / 20, alpha: 1), bottom: NSColor(red: 0.9, green: 0.3, blue: 0.3, alpha: 1)), letter: ["A", "\(index)"], font: .systemFont(ofSize: 17, weight: .medium), cornerRadius: nil), bubble: false).start(next: { image = $0 })
                result.append(image!)
            }
            result.append(generateDisplayOrPlain(CGSize(width: 290, height: 424)) { size, context in
                context.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
                context.fill(CGRect(origin: .zero, size: size))
            }!)
            return result
        }
        func measure(_ convert: Bool) -> (Double, Double) {
            var views: [NSView] = []
            let caBefore = coreAnimationDirty()
            let fpBefore = physFootprintMB()
            autoreleasepool {
                let list = images(convert)
                for (index, image) in list.enumerated() {
                    let view = NSView(frame: index == list.count - 1 ? CGRect(x: 300, y: 10, width: 290, height: 424) : CGRect(x: 10 + CGFloat(index % 5) * 55, y: 10 + CGFloat(index / 5) * 55, width: 50, height: 50))
                    view.wantsLayer = true
                    view.layer!.contents = image
                    host.addSubview(view)
                    views.append(view)
                }
                pump(0.5)
            }
            let caAfter = coreAnimationDirty()
            let fpAfter = physFootprintMB()
            for view in views {
                view.removeFromSuperview()
                view.layer?.contents = nil
            }
            views.removeAll()
            pump(0.5)
            return (caAfter - caBefore, fpAfter - fpBefore)
        }
        _ = measure(true)
        var deltas: [(Bool, Double, Double)] = []
        for round in 0 ..< 3 {
            for convert in (round % 2 == 0 ? [false, true] : [true, false]) {
                let (ca, fp) = measure(convert)
                deltas.append((convert, ca, fp))
            }
        }
        for (convert, ca, fp) in deltas {
            print(String(format: "[lab] CA copies %@: CoreAnimation/IOSurface/IOAccelerator categories %+.2f MB, phys_footprint %+.2f MB (17 avatars 100x100 px + 1 shimmer 580x848 px)", convert ? "display-space images" : "DeviceRGB images   ", ca, fp))
        }
    }
}

private func generateDisplayOrPlain(_ size: CGSize, _ draw: (CGSize, CGContext) -> Void) -> CGImage? {
    return currentDisplayColorSpace() == nil ? generateImage(size, rotatedContext: draw) : generateDisplayImage(size, rotatedContext: draw)
}

private func generateDisplayOrPlainFlat(_ size: CGSize, _ draw: (CGSize, CGContext) -> Void) -> CGImage? {
    return currentDisplayColorSpace() == nil ? generateImage(size, contextGenerator: draw) : generateDisplayImage(size, contextGenerator: draw)
}
