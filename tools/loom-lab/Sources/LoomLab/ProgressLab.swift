#if DEBUG
import AppKit
import LoomCompiler
import LoomCore
@testable import LoomNative
@testable import LoomUI
@testable import TGUIKit

enum ProgressLab {
    struct Case {
        let name: String
        let d: CGFloat
        let back: NSColor
        let backHex: String
        let fore: NSColor
        let foreHex: String
        let lineWidth: CGFloat
        let twist: Bool
        let from: (String, Float)
        let to: (String, Float)
        let duration: Double
        var cutout = false
        var cancelIcon = false
        var icon = false
        var badge: CGRect? = nil
        var clockwise = true
    }

    static func legacyState(_ s: (String, Float)) -> RadialProgressState {
        switch s.0 {
        case "remote": return .Remote
        case "fetching": return .Fetching(progress: s.1, force: false)
        case "impossible": return .ImpossibleFetching(progress: s.1, force: false)
        case "play": return .Play
        case "success": return .Success
        case "icon": return .Icon(image: iconImage)
        default: return .None
        }
    }

    static let iconImage: CGImage = {
        let ctx = CGContext(data: nil, width: 28, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 4, y: 2, width: 7, height: 28))
        ctx.fill(CGRect(x: 17, y: 2, width: 7, height: 20))
        ctx.fillEllipse(in: CGRect(x: 16, y: 22, width: 9, height: 9))
        return ctx.makeImage()!
    }()

    static let crossImage: CGImage = {
        let ctx = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(3)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 5, y: 5)); ctx.addLine(to: CGPoint(x: 19, y: 19))
        ctx.move(to: CGPoint(x: 19, y: 5)); ctx.addLine(to: CGPoint(x: 5, y: 19))
        ctx.strokePath()
        return ctx.makeImage()!
    }()

    static let media = (NSColor.black.withAlphaComponent(0.6), "#00000099", NSColor.white, "#ffffff")
    static let accent = NSColor(srgbRed: 0x24 / 255.0, green: 0x81 / 255.0, blue: 0xcc / 255.0, alpha: 1)
    static let disc = (NSColor.white, "#ffffff", NSColor(srgbRed: 0x24 / 255.0, green: 0x81 / 255.0, blue: 0xcc / 255.0, alpha: 1), "#2481cc")

    static let cases: [Case] = [
        Case(name: "flow", d: 40, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: true, from: ("remote", 0), to: ("fetching", 0.3), duration: 0.7),
        Case(name: "progress", d: 40, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: true, from: ("fetching", 0.3), to: ("fetching", 0.6), duration: 0.2),
        Case(name: "success", d: 40, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: true, from: ("fetching", 0.6), to: ("success", 0), duration: 0.34),
        Case(name: "cancel", d: 40, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: true, from: ("fetching", 0.4), to: ("remote", 0), duration: 0.3),
        Case(name: "play", d: 40, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: true, from: ("none", 0), to: ("play", 0), duration: 0.22),
        Case(name: "small", d: 20, back: .clear, backHex: "clear", fore: accent, foreHex: "#2481cc", lineWidth: 2, twist: true, from: ("none", 0), to: ("fetching", 0.5), duration: 0.22),
        Case(name: "play30", d: 30, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: true, from: ("fetching", 0.5), to: ("play", 0), duration: 0.34),
        Case(name: "impossible", d: 40, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: true, from: ("impossible", 0.2), to: ("impossible", 0.8), duration: 0.2),
        Case(name: "file37", d: 37, back: disc.0, backHex: disc.1, fore: disc.2, foreHex: disc.3, lineWidth: 2, twist: true, from: ("remote", 0), to: ("fetching", 0.25), duration: 0.7),
        Case(name: "success32", d: 32, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: true, from: ("fetching", 0.7), to: ("success", 0), duration: 0.34),
        Case(name: "icon", d: 40, back: disc.0, backHex: disc.1, fore: disc.2, foreHex: disc.3, lineWidth: 2, twist: true, from: ("fetching", 0.5), to: ("icon", 0), duration: 0.34, icon: true),
        Case(name: "cancelicon", d: 40, back: .clear, backHex: "clear", fore: .white, foreHex: "#ffffff", lineWidth: 2, twist: true, from: ("remote", 0), to: ("fetching", 0.35), duration: 0.34, cancelIcon: true),
        Case(name: "translucent", d: 40, back: .clear, backHex: "clear", fore: NSColor.white.withAlphaComponent(0.8), foreHex: "#ffffffcc", lineWidth: 3, twist: false, from: ("fetching", 0.2), to: ("fetching", 0.45), duration: 0.2),
        Case(name: "cross-alpha", d: 40, back: media.0, backHex: media.1, fore: NSColor.white.withAlphaComponent(0.8), foreHex: "#ffffffcc", lineWidth: 2, twist: true, from: ("fetching", 0.3), to: ("remote", 0), duration: 0.3),
        Case(name: "cutout", d: 40, back: disc.0, backHex: disc.1, fore: disc.2, foreHex: disc.3, lineWidth: 2, twist: true, from: ("remote", 0), to: ("fetching", 0.3), duration: 0.7, cutout: true),
        Case(name: "cutout-done", d: 40, back: disc.0, backHex: disc.1, fore: disc.2, foreHex: disc.3, lineWidth: 2, twist: true, from: ("fetching", 0.6), to: ("icon", 0), duration: 0.34, cutout: true, icon: true),
        Case(name: "cutout-still", d: 40, back: disc.0, backHex: disc.1, fore: disc.2, foreHex: disc.3, lineWidth: 2, twist: false, from: ("fetching", 0.3), to: ("success", 0), duration: 0.34, cutout: true),
        Case(name: "badge", d: 40, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: false, from: ("fetching", 0.3), to: ("fetching", 0.7), duration: 0.2, badge: CGRect(x: 24, y: 19, width: 22, height: 22)),
        Case(name: "counter", d: 40, back: media.0, backHex: media.1, fore: media.2, foreHex: media.3, lineWidth: 2, twist: false, from: ("fetching", 0.6), to: ("fetching", 0.2), duration: 0.2, clockwise: false),
    ]

    static let cell: CGFloat = 60

    static func window(_ x: CGFloat, _ size: NSSize, _ dark: Bool) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: x, y: 60, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.colorSpace = .sRGB
        w.backgroundColor = dark ? NSColor(srgbRed: 0x1c / 255.0, green: 0x1c / 255.0, blue: 0x1e / 255.0, alpha: 1) : .white
        w.orderFrontRegardless()
        return w
    }

    static func capture(_ w: NSWindow) -> CGImage? {
        CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution])
    }

    static func pixels(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    static func diff(_ a: CGImage, _ b: CGImage) -> (over2: Int, over3: Int, max: Int) {
        guard a.width == b.width, a.height == b.height else { return (-1, -1, 255) }
        let pa = pixels(a), pb = pixels(b)
        var o2 = 0, o3 = 0, mx = 0
        for i in stride(from: 0, to: pa.count, by: 4) {
            var m = 0
            for c in 0..<3 { m = max(m, abs(Int(pa[i + c]) - Int(pb[i + c]))) }
            if m > 2 { o2 += 1 }
            if m > 3 { o3 += 1 }
            mx = max(mx, m)
        }
        return (o2, o3, mx)
    }

    static func save(_ image: CGImage, _ path: String) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    static func loomSource(_ c: Case) -> String {
        let back = c.backHex == "clear" ? "" : ".background(\"\(c.backHex)\")"
        var args = "lineWidth: \(c.lineWidth), twist: \(c.twist), animated: a"
        if !c.clockwise { args += ", clockwise: false" }
        if c.cutout { args += ", cutout: true" }
        if c.cancelIcon { args += ", cancelIcon: \"lab.cross\"" }
        if c.icon { args += ", image: \"lab.icon\"" }
        if let b = c.badge { args += ", badge: [\(Int(b.minX)), \(Int(b.minY)), \(Int(b.width)), \(Int(b.height))]" }
        return """
        state s = "none"
        state p = 0
        state a = false
        ZStack {
            RadialProgress(s, progress: p, \(args)).frame(width: \(Int(c.d)), height: \(Int(c.d))).color("\(c.foreHex)")\(back)
        }.frame(width: \(Int(cell)), height: \(Int(cell)))
        """
    }

    static func run(out: String, dark: Bool) {
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        RadialProgressView.reduceMotion = { false }
        LoomView.framesIgnoreOcclusion = true
        var report: [String] = []
        let size = NSSize(width: cell, height: cell)
        var worst = (0, 0, 0)
        for c in cases {
            let lw = window(40, size, dark)
            let mw = window(140, size, dark)
            let board = View(frame: NSRect(origin: .zero, size: size))
            lw.contentView = board
            let doc = try! LoomCompiler.compile(loomSource(c))
            var theme: LoomTheme = dark ? .dark : .light
            theme.images = { $0 == "lab.icon" ? iconImage : $0 == "lab.cross" ? crossImage : nil }
            let loom = LoomView(document: doc, theme: theme, frame: NSRect(origin: .zero, size: size))
            mw.contentView = loom
            let t0 = CACurrentMediaTime()
            var virtual = t0
            RadialProgressView.currentTime = { virtual }
            let roots = [board.layer!, loom.layer!]
            for r in roots { r.speed = 0; r.timeOffset = t0 }
            pump(0.05)
            let legacy = RadialProgressView(theme: RadialProgressTheme(backgroundColor: c.back, foregroundColor: c.fore, cancelFetchingIcon: c.cancelIcon ? crossImage : nil, lineWidth: c.lineWidth, clockwise: c.clockwise, blendMode: c.cutout ? .clear : .normal), twist: c.twist, size: NSSize(width: c.d, height: c.d))
            legacy.setFrameOrigin(NSPoint(x: floor((cell - c.d) / 2), y: floor((cell - c.d) / 2)))
            board.addSubview(legacy)
            legacy.badge = c.badge
            legacy.state = legacyState(c.from)
            loom.runtime.set("s", .string(c.from.0))
            loom.runtime.set("p", .double(Double(c.from.1)))
            loom.updateNow()
            loom.runtime.set("a", .bool(true))
            loom.updateNow()
            CATransaction.flush()
            let t1 = t0 + 0.5
            virtual = t1
            for r in roots { r.timeOffset = t1 }
            pump(0.1)
            legacy.setState(legacyState(c.to), animated: true)
            loom.runtime.set("s", .string(c.to.0))
            loom.runtime.set("p", .double(Double(c.to.1)))
            loom.updateNow()
            var line = "\(c.name):"
            var tick = 0
            for f in [0.0, 0.25, 0.5, 0.75, 1.0] {
                let target = Int((f * c.duration * 120).rounded())
                while tick < target {
                    tick += 1
                    virtual = t1 + Double(tick) / 120
                    for r in roots { r.timeOffset = virtual }
                    legacy.advanceForTesting(to: virtual)
                    CATransaction.flush()
                }
                virtual = t1 + Double(tick) / 120
                board.layer!.timeOffset = virtual
                loom.layer!.timeOffset = virtual
                legacy.setNeedsDisplay()
                pump(0.15)
                guard let a = capture(lw), let b = capture(mw) else { line += " capture failed"; continue }
                let d = diff(a, b)
                worst = (max(worst.0, d.over2), max(worst.1, d.over3), max(worst.2, d.max))
                line += String(format: " %d%%: %d px>2 %d px>3 max %d;", Int(f * 100), d.over2, d.over3, d.max)
                save(a, "\(out)/\(c.name)-\(Int(f * 100))-legacy.png")
                save(b, "\(out)/\(c.name)-\(Int(f * 100))-loom.png")
            }
            report.append(line)
            print(line)
            RadialProgressView.currentTime = { CACurrentMediaTime() }
            lw.orderOut(nil); mw.orderOut(nil)
            lw.contentView = nil; mw.contentView = nil
        }
        report.append("worst: \(worst.0) px>2, \(worst.1) px>3, max \(worst.2)")
        print(report.last!)
        infinite(out: out, dark: dark, report: &report)
        try? report.joined(separator: "\n").write(toFile: out + "/diff.txt", atomically: true, encoding: .utf8)
    }

    static func infinite(out: String, dark: Bool, report: inout [String]) {
        let size = NSSize(width: cell, height: cell)
        for (name, progress) in [("infinite", nil), ("infinite-determinate", 0.4)] as [(String, CGFloat?)] {
            let lw = window(40, size, dark)
            let mw = window(140, size, dark)
            let board = View(frame: NSRect(origin: .zero, size: size))
            lw.contentView = board
            let source = """
            state show = false
            ZStack {
                if show { InfiniteProgress(\(progress.map { "\($0)" } ?? "nil"), lineWidth: 2).frame(width: 30, height: 30).color("#2481cc") }
            }.frame(width: 60, height: 60)
            """
            let loom = LoomView(document: try! LoomCompiler.compile(source), theme: dark ? .dark : .light, frame: NSRect(origin: .zero, size: size))
            mw.contentView = loom
            let t0 = CACurrentMediaTime()
            let roots = [board.layer!, loom.layer!]
            for r in roots { r.speed = 0; r.timeOffset = t0 }
            pump(0.05)
            let legacy = InfiniteProgressView(color: accent, lineWidth: 2)
            legacy.frame = NSRect(x: 15, y: 15, width: 30, height: 30)
            board.addSubview(legacy)
            legacy.progress = progress
            loom.runtime.set("show", .bool(true))
            loom.updateNow()
            CATransaction.flush()
            var line = "\(name):"
            for f in [0.0, 0.25, 0.5, 0.75, 1.0] {
                for r in roots { r.timeOffset = t0 + f * 2.5 }
                pump(0.15)
                guard let a = capture(lw), let b = capture(mw) else { continue }
                let d = diff(a, b)
                line += String(format: " %d%%: %d px>2 %d px>3 max %d;", Int(f * 100), d.over2, d.over3, d.max)
                save(a, "\(out)/\(name)-\(Int(f * 100))-legacy.png")
                save(b, "\(out)/\(name)-\(Int(f * 100))-loom.png")
            }
            report.append(line)
            print(line)
            lw.orderOut(nil); mw.orderOut(nil)
        }
    }
}
#endif
