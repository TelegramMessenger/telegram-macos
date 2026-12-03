import AppKit
import HostedRows
import TGUIKit
import TelegramTheme
import LoomUI

enum Shot {
    private typealias CaptureFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    private static let captureWindow: CaptureFunction? = {
        guard let coreGraphics = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let symbol = dlsym(coreGraphics, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: CaptureFunction.self)
    }()

    static func captureOnScreen(_ window: NSWindow) -> CGImage? {
        capture(window, offscreen: false)
    }

    private static func capture(_ window: NSWindow, offscreen: Bool) -> CGImage? {
        if offscreen {
            return captureOffscreen(window)
        }
        guard let capture = captureWindow else { return nil }
        return capture(.null, CGWindowListOption.optionIncludingWindow.rawValue, CGWindowID(window.windowNumber), CGWindowImageOption.boundsIgnoreFraming.rawValue)?.takeRetainedValue()
    }

    private static func captureOffscreen(_ window: NSWindow) -> CGImage? {
        guard let view = window.contentView, let layer = view.layer else { return nil }
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        func invalidate(_ view: NSView) {
            view.layer?.setNeedsDisplay()
            view.subviews.forEach(invalidate)
        }
        func display(_ layer: CALayer) {
            layer.displayIfNeeded()
            layer.sublayers?.forEach(display)
        }
        invalidate(view)
        display(layer)
        let scale = window.backingScaleFactor
        var drawnViews: [(layer: CALayer, original: Any?, backing: CALayer)] = []
        func drawBackingStores(_ view: NSView) {
            guard !view.isHidden else { return }
            if let layer = view.layer, let image = rasterBacking(of: view, layer: layer, scale: scale) {
                let backing = CALayer()
                backing.frame = layer.bounds
                backing.contentsScale = scale
                backing.contents = image
                drawnViews.append((layer, layer.contents, backing))
                layer.contents = nil
                layer.insertSublayer(backing, at: 0)
            }
            view.subviews.forEach(drawBackingStores)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            for (layer, original, backing) in drawnViews {
                backing.removeFromSuperlayer()
                layer.contents = original
            }
            CATransaction.commit()
        }
        drawBackingStores(view)
        guard let context = bitmapContext(size: view.bounds.size, scale: scale) else { return nil }
        let width = context.width
        let height = context.height
        context.setFillColor((window.backgroundColor.usingColorSpace(.sRGB) ?? window.backgroundColor).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        layer.render(in: context)
        return context.makeImage()
    }

    private static func rasterBacking(of view: NSView, layer: CALayer, scale: CGFloat) -> CGImage? {
        let draw: (CALayer, CGContext) -> Void
        if let view = view as? View, view.displayDelegate != nil || !view.wantsUpdateLayer {
            draw = view.draw
        } else if let row = view as? HostedRowView {
            draw = row.draw
        } else {
            return nil
        }
        guard let bitmap = bitmapContext(size: layer.bounds.size, scale: scale) else { return nil }
        if view.isFlipped {
            bitmap.translateBy(x: 0, y: CGFloat(bitmap.height))
        }
        bitmap.scaleBy(x: scale, y: view.isFlipped ? -scale : scale)
        bitmap.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: view.isFlipped)
        draw(layer, bitmap)
        NSGraphicsContext.restoreGraphicsState()
        return hasVisibleInk(bitmap) ? bitmap.makeImage() : nil
    }

    private static func bitmapContext(size: CGSize, scale: CGFloat) -> CGContext? {
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        guard width > 0, height > 0 else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func hasVisibleInk(_ bitmap: CGContext) -> Bool {
        guard let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        for y in 0..<bitmap.height {
            let row = bytes.advanced(by: y * bitmap.bytesPerRow)
            for x in 0..<bitmap.width where row[x * 4 + 3] != 0 { return true }
        }
        return false
    }

    static func write(_ image: CGImage, _ path: String) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    static func rgba(_ image: CGImage, width: Int, height: Int) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return data
    }

    static func diff(_ a: CGImage, _ b: CGImage, out: String) -> (count: Int, maxDelta: Int) {
        let w = min(a.width, b.width), h = min(a.height, b.height)
        let pa = rgba(a, width: w, height: h), pb = rgba(b, width: w, height: h)
        var mark = pa
        var count = 0, maxDelta = 0
        for i in 0..<(w * h) {
            var d = 0
            for c in 0..<3 { d = max(d, abs(Int(pa[i * 4 + c]) - Int(pb[i * 4 + c]))) }
            maxDelta = max(maxDelta, d)
            if d > 2 {
                count += 1
                mark[i * 4] = 255; mark[i * 4 + 1] = 0; mark[i * 4 + 2] = 0; mark[i * 4 + 3] = 255
            } else {
                for c in 0..<3 { mark[i * 4 + c] = UInt8(min(255, 128 + Int(mark[i * 4 + c]) / 2)) }
            }
        }
        let ctx = CGContext(data: &mark, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if let image = ctx.makeImage() { write(image, out) }
        return (count + abs(a.width * a.height - b.width * b.height), maxDelta)
    }

    static func run(scene: ScreenScene, variant: String, out: String, update: Bool, act: String?, noise: Bool) -> Bool {
        let offscreen = ProcessInfo.processInfo.environment["SCREENLAB_OFFSCREEN"] == "1"
        if offscreen {
            System.liquidGlass = false
            System.blurEnabled = false
        }
        Bootstrap.install()
        let screen = offscreen ? nil : NSScreen.main
        if !offscreen && screen == nil {
            print("shot \(scene.name)/\(variant): WindowServer has no display")
            return false
        }
        _ = LabLoom.environment
        scene.prepare()
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        var images: [String: CGImage] = [:]
        let sides = scene.legacy == nil ? (noise ? ["loom", "loom-repeat"] : ["loom"]) : noise ? ["legacy", "loom", "legacy-repeat"] : ["legacy", "loom"]
        for (i, name) in sides.enumerated() {
            let window = PerfSide.window(scene.windowSize, index: i)
            if let screen {
                window.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.maxY - 40))
                window.orderFrontRegardless()
            }
            guard let make = name.hasPrefix("loom") ? scene.loom : scene.legacy else { return false }
            let side = make(variant)
            defer {
                PerfSide.close(side)
                window.close()
            }
            guard PerfSide.show(side, in: window), Measure.spin(until: side.ready) else {
                print("shot \(scene.name)/\(variant): \(name) did not open")
                return false
            }
            Measure.pump(1.0)
            if update {
                side.update()
                guard Measure.spin(until: side.applied) else {
                    print("shot \(scene.name)/\(variant): \(name) did not update")
                    return false
                }
                Measure.pump(0.8)
            }
            if let act { Actions.run(act, side: side, window: window); Measure.pump(0.8) }
            guard side.prepareShot?(window) != false else {
                print("shot \(scene.name)/\(variant): \(name) did not reach the requested state")
                return false
            }
            _ = window.makeFirstResponder(nil)
            Measure.pump(0.3)
            guard let image = capture(window, offscreen: offscreen) else {
                print("shot \(scene.name)/\(variant): \(name) capture failed")
                return false
            }
            images[name] = image
            write(image, "\(out)/\(name).png")
            if !noise && name == "legacy" {
                Measure.pump(0.25)
                if let repeatImage = capture(window, offscreen: offscreen) {
                    let (count, _) = diff(image, repeatImage, out: "\(out)/legacy-repeat-diff.png")
                    print("legacy repeat \(scene.name)/\(variant): \(count) px over 2/255")
                }
            }
        }
        if scene.legacy == nil {
            guard let b = images["loom"] else {
                print("shot \(scene.name)/\(variant): capture failed")
                return false
            }
            var report = "shot \(scene.name)/\(variant)\(update ? "+update" : "")\(act.map { "+" + $0 } ?? "") \(theme.colors.isDark ? "night" : "day"): loom only, \(b.width)x\(b.height)\n"
            if noise, let repeated = images["loom-repeat"], repeated.width == b.width, repeated.height == b.height {
                let floor = diff(b, repeated, out: "\(out)/noise-diff.png")
                report += "loom repeat: \(floor.count) px over 2/255, max delta \(floor.maxDelta)\n"
            }
            print(report, terminator: "")
            try? report.write(toFile: "\(out)/diff.txt", atomically: true, encoding: .utf8)
            return true
        }
        guard let a = images["legacy"], let b = images["loom"] else {
            print("shot \(scene.name)/\(variant): capture failed")
            return false
        }
        guard a.width == b.width, a.height == b.height else {
            print("shot \(scene.name)/\(variant): legacy and Loom captured different pixel sizes")
            return false
        }
        let (count, maxDelta) = diff(a, b, out: "\(out)/diff.png")
        var report = "shot \(scene.name)/\(variant)\(update ? "+update" : "")\(act.map { "+" + $0 } ?? "") \(theme.colors.isDark ? "night" : "day"): \(count) px over 2/255, max delta \(maxDelta)\n"
        if noise {
            guard let repeated = images["legacy-repeat"], a.width == repeated.width, a.height == repeated.height else {
                print("shot \(scene.name)/\(variant): legacy repeat capture missing or a different pixel size")
                return false
            }
            let floor = diff(a, repeated, out: "\(out)/noise-diff.png")
            report += "legacy repeat: \(floor.count) px over 2/255, max delta \(floor.maxDelta)\n"
        }
        print(report, terminator: "")
        try? report.write(toFile: "\(out)/diff.txt", atomically: true, encoding: .utf8)
        return true
    }
}

enum Actions {
    static func run(_ name: String, side: ScreenSide, window: NSWindow) {
        if name == "chart-drag" {
            guard let target = ChartDragTarget(side: side) else { print("act chart-drag: no range selector"); return }
            target.send(.leftMouseDown, fraction: 1)
            for step in 1...20 {
                target.send(.leftMouseDragged, fraction: 1 - Double(step) / 40)
                Measure.pump(1.0 / 60.0)
            }
            target.send(.leftMouseUp, fraction: 0.5)
            return
        }
        if firstTextView(side.content.view) == nil, let loom = loomView(side.content.view) {
            _ = loom.focusField(id: "slug") || loom.focusField(id: "username")
            Measure.pump(0.3)
        }
        guard let field = firstTextView(side.content.view) else { print("act \(name): no field"); return }
        window.makeFirstResponder(field)
        Measure.pump(0.2)
        switch name {
        case "backspace-all":
            for _ in 0..<40 { field.deleteBackward(nil); Measure.pump(0.02) }
        case "home-type":
            field.setSelectedRange(NSMakeRange(0, 0))
            Measure.pump(0.1)
            field.insertText("x", replacementRange: field.selectedRange())
        case "type":
            field.insertText("b", replacementRange: field.selectedRange())
        default:
            break
        }
        Measure.pump(0.3)
        print("act \(name): field '\(field.string)' selection \(field.selectedRange())")
    }

    static func loomView(_ view: NSView) -> LoomView? {
        if let v = view as? LoomView { return v }
        for v in view.subviews { if let l = loomView(v) { return l } }
        return nil
    }

    static func firstTextView(_ view: NSView) -> NSTextView? {
        if let t = view as? NSTextView, t.isEditable { return t }
        for v in view.subviews { if let t = firstTextView(v) { return t } }
        return nil
    }
}
