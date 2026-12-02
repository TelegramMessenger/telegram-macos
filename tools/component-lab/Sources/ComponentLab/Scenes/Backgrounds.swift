import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum BackgroundsScene: LabScene {
    static let name = "backgrounds"
    static let summary = "TGUIKit ShadowView, VisualEffect and BackgroundView vs the prelude EdgeShadow, backdrop(material: \"window\") and Wallpaper (K-006)"

    static let size = NSSize(width: 240, height: 100)
    static let cell: CGFloat = 20
    static let palette: [String] = ["#ff2d55", "#ffffff", "#007aff", "#000000", "#34c759", "#ffcc00", "#5856d6", "#ffffff", "#ff9500", "#000000", "#30b0c7", "#af52de", "#ffffff"]

    static func color(_ hex: String) -> NSColor {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    static var columns: Int { Int(size.width / cell) }
    static var rows: Int { Int(size.height / cell) }
    static func cellColor(_ c: Int, _ r: Int) -> String { palette[(c + r * 5) % palette.count] }

    static func checker() -> LabCanvas {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        for r in 0..<rows {
            for c in 0..<columns {
                let v = NSView(frame: NSRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell))
                v.wantsLayer = true
                v.layer?.backgroundColor = color(cellColor(c, r)).cgColor
                container.addSubview(v)
            }
        }
        return container
    }

    static var loomChecker: String {
        var rowsSource: [String] = []
        for r in 0..<rows {
            let cells = (0..<columns).map { "VStack {}.frame(width: \(Int(cell)), height: \(Int(cell))).background(\"\(cellColor($0, r))\")" }.joined(separator: " ")
            rowsSource.append("HStack(spacing: 0) { \(cells) }")
        }
        return "VStack(spacing: 0) { \(rowsSource.joined(separator: " ")) }"
    }

    static func wrap(_ body: String, checker: Bool = true) -> String {
        "ZStack(alignment: .topLeading) { \(checker ? loomChecker : "") \(body) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static let shadowFrame = NSRect(x: 20, y: 20, width: 200, height: 60)

    static func shadow(_ env: LabEnv, direction: ShadowDirection, color: (LabEnv) -> NSColor, checker: Bool = true) -> NSView {
        let container = checker ? self.checker() : LabCanvas(frame: NSRect(origin: .zero, size: size))
        let s = ShadowView(frame: shadowFrame)
        s.direction = direction
        s.shadowBackground = color(env)
        container.addSubview(s)
        return container
    }

    static func placed(_ body: String, _ frame: NSRect) -> String {
        "HStack(spacing: 0) { \(body).frame(width: \(Int(frame.width)), height: \(Int(frame.height))) }.padding(leading: \(Int(frame.minX)), top: \(Int(frame.minY)))"
    }

    static let effectFrame = NSRect(x: 20, y: 20, width: 200, height: 60)

    static func effect(_ env: LabEnv, frame: NSRect = effectFrame, tint: NSColor? = nil, radius: CGFloat = 0, masks: Bool = false, opacity: Float = 1, checker: Bool = true) -> NSView {
        let container = checker ? self.checker() : LabCanvas(frame: NSRect(origin: .zero, size: size))
        let v = VisualEffect(frame: frame)
        if let tint = tint { v.bgColor = tint }
        if radius > 0 { v.layer?.cornerRadius = radius }
        if masks { v.layer?.masksToBounds = true }
        v.layer?.opacity = opacity
        container.addSubview(v)
        return container
    }

    static func effectMask() -> CGImage? {
        let w = Int(effectFrame.width * 2), h = Int(effectFrame.height * 2)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: 2, y: 2)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: effectFrame.width, height: effectFrame.height), cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.addEllipse(in: CGRect(x: 30, y: 12, width: 36, height: 36))
        ctx.fillPath(using: .evenOdd)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.fill(CGRect(x: 120, y: 0, width: 40, height: 20))
        return ctx.makeImage()
    }

    static let patternPixels = CGSize(width: 240, height: 400)

    static func pattern() -> CGImage? {
        let w = Int(patternPixels.width), h = Int(patternPixels.height)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillEllipse(in: CGRect(x: 20, y: 20, width: 80, height: 80))
        ctx.fill(CGRect(x: 140, y: 60, width: 70, height: 30))
        ctx.fillEllipse(in: CGRect(x: 60, y: 200, width: 120, height: 60))
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(8)
        ctx.stroke(CGRect(x: 30, y: 300, width: 180, height: 70))
        ctx.fill(CGRect(x: 0, y: 150, width: 20, height: 20))
        return ctx.makeImage()
    }

    static func labTheme(_ env: LabEnv) -> PresentationTheme {
        let t = PresentationTheme(colors: env.palette, search: presentation.search, inputTheme: presentation.inputTheme)
        updateTheme(t)
        return t
    }

    static let wallpaperBig = NSSize(width: 300, height: 520)
    static let wallpaperSmall = NSSize(width: 240, height: 160)
    static let two = ["#7FA381", "#FFF5C5"]
    static let four = ["#7FA381", "#FFF5C5", "#336F55", "#FBE37D"]

    static func wallpaper(_ env: LabEnv, _ size: NSSize, staticPhases: Int = 0, _ mode: (LabEnv) -> TableBackgroundMode) -> NSView {
        _ = labTheme(env)
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        let v = BackgroundView(frame: NSRect(origin: .zero, size: size))
        v.useSharedAnimationPhase = false
        v.backgroundMode = mode(env)
        for _ in 0..<staticPhases { v.doAction() }
        container.addSubview(v)
        v.updateLayout(size: size, transition: .immediate)
        return container
    }

    static let sharedPattern = NSImage(cgImage: pattern()!, size: NSSize(width: patternPixels.width / 2, height: patternPixels.height / 2))
    static func patternImage() -> NSImage { sharedPattern }

    static func list(_ hex: [String]) -> String { "[" + hex.map { "\"\($0)\"" }.joined(separator: ", ") + "]" }

    static func wallpaperVariant(_ name: String, _ size: NSSize, _ mode: @escaping (LabEnv) -> TableBackgroundMode, _ loom: String) -> LabVariant {
        LabVariant(name: name, size: size, legacy: { wallpaper($0, size, mode) }, loom: "ZStack(alignment: .topLeading) { \(loom).frame(width: \(Int(size.width)), height: \(Int(size.height))) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)")
    }

    static func wallpaperVariants() -> [LabVariant] {
        var out: [LabVariant] = []
        let c2 = two.map(color), c4 = four.map(color)
        out.append(wallpaperVariant("wp-plain", wallpaperSmall, { _ in .plain }, "Rect().background(.card)"))
        out.append(wallpaperVariant("wp-color", wallpaperSmall, { _ in .color(color: color("#7FA381")) }, "Wallpaper(colors: [\"#7FA381\"])"))
        for (size, tag) in [(wallpaperBig, ""), (wallpaperSmall, "-small")] {
            for r: Int32 in [0, 45, 90, 200] {
                out.append(wallpaperVariant("wp-gradient2-r\(r)\(tag)", size, { _ in .gradient(colors: c2, rotation: r) }, "Wallpaper(colors: \(list(two)), rotation: \(r))"))
            }
            out.append(wallpaperVariant("wp-gradient4\(tag)", size, { _ in .gradient(colors: c4, rotation: nil) }, "Wallpaper(colors: \(list(four)))"))
            out.append(wallpaperVariant("wp-pattern4\(tag)", size, { _ in .background(image: patternImage(), intensity: 50, colors: c4, rotation: nil, metadata: nil) }, "Wallpaper(colors: \(list(four)), pattern: \"wallpaper.pattern\", intensity: 50)"))
            out.append(wallpaperVariant("wp-pattern2\(tag)", size, { _ in .background(image: patternImage(), intensity: -40, colors: c2, rotation: 45, metadata: nil) }, "Wallpaper(colors: \(list(two)), rotation: 45, pattern: \"wallpaper.pattern\", intensity: -40)"))
            out.append(wallpaperVariant("wp-pattern1\(tag)", size, { _ in .background(image: patternImage(), intensity: 50, colors: [color("#336F55")], rotation: nil, metadata: nil) }, "Wallpaper(colors: [\"#336F55\"], pattern: \"wallpaper.pattern\", intensity: 50)"))
            out.append(wallpaperVariant("wp-pattern0\(tag)", size, { _ in .background(image: patternImage(), intensity: 50, colors: nil, rotation: nil, metadata: nil) }, "Wallpaper(pattern: \"wallpaper.pattern\")"))
        }
        var morph = LabVariant(name: "wp-morph", size: wallpaperSmall, legacy: { wallpaper($0, wallpaperSmall, { _ in .background(image: patternImage(), intensity: 50, colors: c4, rotation: nil, metadata: nil) }) }, loom: "ZStack(alignment: .topLeading) { Wallpaper(colors: \(list(four)), pattern: \"wallpaper.pattern\", intensity: 50, phase: phase).frame(width: 240, height: 160) }.frame(width: 240, height: 160).background(.card)", decls: "state phase = 0", animate: .update)
        morph.perfLegacyUpdate = { root in (root.subviews.first as? BackgroundView)?.doAction() }
        morph.perfLoomUpdate = ["phase": .int(7)]
        out.append(morph)
        var morphed = morph
        morphed.name = "wp-morphed"
        morphed.animate = nil
        morphed.legacy = { wallpaper($0, wallpaperSmall, staticPhases: 1, { _ in .background(image: patternImage(), intensity: 50, colors: c4, rotation: nil, metadata: nil) }) }
        morphed.inputs = [.act(legacy: { _ in }, loom: { v in
            guard let lv = v as? LoomView else { return }
            lv.runtime.set("phase", .int(7))
            lv.updateNow()
        }), .act(legacy: { _ in pump(0.7) }, loom: { _ in })]
        out.append(morphed)
        for (name, colors, isTwo) in [("wp-resize", c4, false), ("wp-resize2", c2, true)] {
            let canvas = NSSize(width: 400, height: 600)
            let start = NSSize(width: 360, height: 520)
            let mode: (LabEnv) -> TableBackgroundMode = { _ in .background(image: patternImage(), intensity: isTwo ? -40 : 50, colors: colors, rotation: isTwo ? 45 : nil, metadata: nil) }
            let loomColors = isTwo ? "colors: \(list(two)), rotation: 45, pattern: \"wallpaper.pattern\", intensity: -40" : "colors: \(list(four)), pattern: \"wallpaper.pattern\", intensity: 50"
            var resize = LabVariant(name: name, size: canvas, legacy: { env in
                let container = wallpaper(env, canvas, mode)
                if let v = container.subviews.first as? BackgroundView {
                    v.frame = NSRect(origin: .zero, size: start)
                    v.updateLayout(size: start, transition: .immediate)
                }
                return container
            }, loom: "ZStack(alignment: .topLeading) { Wallpaper(\(loomColors)).frame(width: w, height: h).animation(duration: 0.2, curve: \"easeOut\") }.frame(width: 400, height: 600).background(.card)", decls: "state w = 360\nstate h = 520", animate: .update)
            resize.perfLegacyUpdate = { root in
                guard let v = root.subviews.first as? BackgroundView else { return }
                let transition = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeOut)
                transition.updateFrame(view: v, frame: NSRect(origin: .zero, size: canvas))
                v.updateLayout(size: canvas, transition: transition)
            }
            resize.perfLoomUpdate = ["w": .int(400), "h": .int(600)]
            out.append(resize)
            var startStill = resize
            startStill.name = name + "-start"
            startStill.animate = nil
            out.append(startStill)
            var resized = resize
            resized.name = name + "d"
            resized.animate = nil
            resized.inputs = [.act(legacy: { root in
                resize.perfLegacyUpdate?(root)
                pump(0.5)
            }, loom: { v in
                guard let lv = v as? LoomView else { return }
                lv.runtime.set("w", .int(400))
                lv.runtime.set("h", .int(600))
                lv.updateNow()
                pump(0.5)
            })]
            out.append(resized)
        }
        for (phase, steps) in [(7, 1), (3, 5)] {
            out.append(LabVariant(name: "wp-phase\(phase)", size: wallpaperSmall, legacy: { wallpaper($0, wallpaperSmall, staticPhases: steps, { _ in .background(image: patternImage(), intensity: 50, colors: c4, rotation: nil, metadata: nil) }) }, loom: "ZStack(alignment: .topLeading) { Wallpaper(colors: \(list(four)), pattern: \"wallpaper.pattern\", intensity: 50, phase: \(phase)).frame(width: 240, height: 160) }.frame(width: 240, height: 160).background(.card)"))
        }
        return out
    }

    static func loomWallpaper(_ mode: TableBackgroundMode) -> LoomWallpaperMode? {
        switch mode {
        case let .color(c):
            return .color(c.cgColor)
        case let .gradient(colors, rotation):
            return .gradient(colors.map { $0.cgColor }, rotation: CGFloat(rotation ?? 0))
        case let .background(image, intensity, colors, rotation, _):
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return .pattern(cg, size: image.size, colors: (colors ?? []).map { $0.cgColor }, intensity: CGFloat(intensity ?? 50), rotation: CGFloat(rotation ?? 0))
        case .plain, .tiled:
            return nil
        }
    }

    static func setThemeWallpaper(_ view: NSView, _ mode: TableBackgroundMode) {
        guard let lv = view as? LoomView else { return }
        var t = lv.theme
        t.wallpaperProvider = { (loomWallpaper(mode), AnimatedGradientBackgroundView.sharedPhase) }
        lv.theme = t
    }

    static func themeVariant(_ name: String, _ size: NSSize, _ mode: @escaping () -> TableBackgroundMode) -> LabVariant {
        var v = wallpaperVariant(name, size, { _ in mode() }, "Wallpaper()")
        v.loomSetup = { setThemeWallpaper($0, mode()) }
        return v
    }

    static let canvasSize = NSSize(width: 280, height: 300)
    static let cardFrame = NSRect(x: 20, y: 24, width: 240, height: 160)

    static func canvasLegacy(_ env: LabEnv, _ mode: TableBackgroundMode) -> NSView {
        _ = labTheme(env)
        let container = LabCanvas(frame: NSRect(origin: .zero, size: canvasSize))
        container.wantsLayer = true
        let card = View(frame: cardFrame)
        card.layer?.cornerRadius = 10
        card.layer?.masksToBounds = true
        let bg = BackgroundView(frame: NSRect(origin: .zero, size: canvasSize))
        bg.useSharedAnimationPhase = false
        bg.backgroundMode = mode
        card.addSubview(bg)
        bg.updateLayout(size: canvasSize, transition: .immediate)
        let bubble = View(frame: NSRect(x: 45, y: 40, width: 150, height: 80))
        bubble.backgroundColor = presentation.colors.background
        bubble.layer?.cornerRadius = 10
        card.addSubview(bubble)
        container.addSubview(card)
        return container
    }

    static let dockSize = NSSize(width: 300, height: 220)
    static let dockFrame = NSRect(x: 20, y: 20, width: 260, height: 180)

    static func dockLegacy(_ env: LabEnv, _ mode: TableBackgroundMode) -> NSView {
        _ = labTheme(env)
        let container = LabCanvas(frame: NSRect(origin: .zero, size: dockSize))
        container.wantsLayer = true
        let bg = BackgroundView(frame: NSRect(origin: .zero, size: dockSize))
        bg.useSharedAnimationPhase = false
        bg.backgroundMode = mode
        container.addSubview(bg)
        bg.updateLayout(size: dockSize, transition: .immediate)
        let effect = NSVisualEffectView(frame: dockFrame)
        effect.wantsLayer = true
        effect.state = .active
        effect.blendingMode = .withinWindow
        effect.autoresizingMask = []
        effect.material = .light
        effect.layer?.cornerRadius = 10
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        container.addSubview(effect)
        return container
    }

    static func canvasVariant(_ name: String, _ mode: @escaping () -> TableBackgroundMode) -> LabVariant {
        let loom = "ZStack(alignment: .topLeading) { HStack(spacing: 0) { ZStack { Wallpaper(canvas: \"screen\"); Rect().frame(width: 150, height: 80).background(.card).cornerRadius(10, curve: \"continuous\") }.frame(width: \(Int(cardFrame.width)), height: \(Int(cardFrame.height))).cornerRadius(10, curve: \"continuous\").clip() }.padding(leading: \(Int(cardFrame.minX)), top: \(Int(cardFrame.minY))) }.frame(width: \(Int(canvasSize.width)), height: \(Int(canvasSize.height))).background(.card)"
        var v = LabVariant(name: name, size: canvasSize, legacy: { canvasLegacy($0, mode()) }, loom: loom)
        v.loomSetup = { setThemeWallpaper($0, mode()) }
        return v
    }

    static let tileCanvas = NSSize(width: 120, height: 160)
    static let tileFrame = NSRect(x: 10, y: 10, width: 100, height: 140)

    static func tileLegacy(_ env: LabEnv, _ mode: TableBackgroundMode?, border: String?) -> NSView {
        _ = labTheme(env)
        let container = LabCanvas(frame: NSRect(origin: .zero, size: tileCanvas))
        container.wantsLayer = true
        let tile = View(frame: tileFrame)
        tile.layer?.cornerRadius = .cornerRadius
        switch border {
        case "accent"?:
            tile.layer?.borderColor = env.palette.accent.cgColor
            tile.layer?.borderWidth = 2
        case "separator"?:
            tile.layer?.borderColor = env.palette.border.cgColor
            tile.layer?.borderWidth = 2
        default:
            break
        }
        if let mode {
            let bg = BackgroundView(frame: tile.bounds)
            bg.useSharedAnimationPhase = false
            bg.backgroundMode = mode
            tile.addSubview(bg)
            bg.updateLayout(size: tile.bounds.size, transition: .immediate)
        }
        container.addSubview(tile)
        return container
    }

    static func tileVariant(_ name: String, _ mode: TableBackgroundMode?, border: String?, _ wallpaper: String?) -> LabVariant {
        let body = wallpaper.map { "\($0).frame(width: \(Int(tileFrame.width)), height: \(Int(tileFrame.height)))" } ?? ""
        let stroke = border.map { ".border(\"\($0)\", 2)" } ?? ""
        let loom = "ZStack(alignment: .topLeading) { HStack(spacing: 0) { ZStack(alignment: .topLeading) { \(body) }.frame(width: \(Int(tileFrame.width)), height: \(Int(tileFrame.height))).cornerRadius(5, curve: \"continuous\").clip()\(stroke) }.padding(leading: \(Int(tileFrame.minX)), top: \(Int(tileFrame.minY))) }.frame(width: \(Int(tileCanvas.width)), height: \(Int(tileCanvas.height))).background(.card)"
        return LabVariant(name: name, size: tileCanvas, legacy: { tileLegacy($0, mode, border: border) }, loom: loom)
    }

    final class TilePatternSource: LoomImageSource {
        let async: Bool
        init(async: Bool) { self.async = async }
        func handles(_ name: String) -> Bool { name.hasPrefix("tile:") }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            guard async else {
                update(BackgroundsScene.pattern(), false)
                return nil
            }
            var cancelled = false
            DispatchQueue.main.async {
                if !cancelled { update(BackgroundsScene.pattern(), false) }
            }
            return LoomImageRequest { cancelled = true }
        }
    }

    static let tileSource = TilePatternSource(async: false)
    static let tileSourceAsync = TilePatternSource(async: true)

    static func tileVariants() -> [LabVariant] {
        let c2 = two.map(color), c4 = four.map(color)
        let p4: TableBackgroundMode = .background(image: patternImage(), intensity: 50, colors: c4, rotation: nil, metadata: nil)
        let p2: TableBackgroundMode = .background(image: patternImage(), intensity: -40, colors: c2, rotation: 45, metadata: nil)
        let sourced = "Wallpaper(colors: \(list(four)), pattern: \"tile:pattern\", intensity: 50)"
        var source4 = tileVariant("tile-pattern4-source", p4, border: "accent", sourced)
        source4.loomImages = tileSource
        var async4 = tileVariant("tile-pattern4-source-async", p4, border: "accent", sourced)
        async4.loomImages = tileSourceAsync
        var source2 = tileVariant("tile-pattern2-source", p2, border: nil, "Wallpaper(colors: \(list(two)), rotation: 45, pattern: \"tile:pattern\", intensity: -40)")
        source2.loomImages = tileSourceAsync
        return [
            tileVariant("tile-empty", nil, border: "separator", nil),
            tileVariant("tile-gradient4", .gradient(colors: c4, rotation: nil), border: nil, "Wallpaper(colors: \(list(four)))"),
            tileVariant("tile-gradient4-selected", .gradient(colors: c4, rotation: nil), border: "accent", "Wallpaper(colors: \(list(four)))"),
            tileVariant("tile-gradient2", .gradient(colors: c2, rotation: 45), border: nil, "Wallpaper(colors: \(list(two)), rotation: 45)"),
            tileVariant("tile-pattern4", p4, border: nil, "Wallpaper(colors: \(list(four)), pattern: \"wallpaper.pattern\", intensity: 50)"),
            tileVariant("tile-pattern4-selected", p4, border: "accent", "Wallpaper(colors: \(list(four)), pattern: \"wallpaper.pattern\", intensity: 50)"),
            tileVariant("tile-pattern2", p2, border: nil, "Wallpaper(colors: \(list(two)), rotation: 45, pattern: \"wallpaper.pattern\", intensity: -40)"),
            source4,
            async4,
            source2,
            tileVariant("tile-pattern1", .background(image: patternImage(), intensity: 50, colors: [color("#336F55")], rotation: nil, metadata: nil), border: nil, "Wallpaper(colors: [\"#336F55\"], pattern: \"wallpaper.pattern\", intensity: 50)"),
        ]
    }

    static func themeVariants() -> [LabVariant] {
        let c2 = two.map(color), c4 = four.map(color)
        var out: [LabVariant] = []
        out.append(themeVariant("wpt-plain", wallpaperSmall, { .plain }))
        out.append(themeVariant("wpt-color", wallpaperSmall, { .color(color: color("#7FA381").withAlphaComponent(0.6)) }))
        out.append(themeVariant("wpt-gradient2", wallpaperBig, { .gradient(colors: c2, rotation: 45) }))
        out.append(themeVariant("wpt-gradient4", wallpaperBig, { .gradient(colors: c4, rotation: nil) }))
        out.append(themeVariant("wpt-pattern4", wallpaperBig, { .background(image: patternImage(), intensity: 50, colors: c4, rotation: nil, metadata: nil) }))
        out.append(themeVariant("wpt-pattern2", wallpaperBig, { .background(image: patternImage(), intensity: -40, colors: c2, rotation: 45, metadata: nil) }))
        out.append(themeVariant("wpt-pattern1", wallpaperSmall, { .background(image: patternImage(), intensity: 50, colors: [color("#336F55")], rotation: nil, metadata: nil) }))
        out.append(themeVariant("wpt-image", wallpaperBig, { .background(image: patternImage(), intensity: nil, colors: nil, rotation: nil, metadata: nil) }))
        out.append(themeVariant("wpt-tiled", wallpaperSmall, { .tiled(image: patternImage()) }))
        var switched = themeVariant("wpt-switch", wallpaperBig, { .gradient(colors: c4, rotation: nil) })
        let next: TableBackgroundMode = .background(image: patternImage(), intensity: -40, colors: c2, rotation: 45, metadata: nil)
        switched.inputs = [.act(legacy: { root in (root.subviews.first as? BackgroundView)?.backgroundMode = next }, loom: { v in
            setThemeWallpaper(v, next)
            (v as? LoomView)?.updateNow()
        })]
        out.append(switched)
        let patterned: TableBackgroundMode = .background(image: patternImage(), intensity: 50, colors: c4, rotation: nil, metadata: nil)
        var morph = LabVariant(name: "wpt-morph", size: wallpaperSmall, legacy: { wallpaper($0, wallpaperSmall, { _ in patterned }) }, loom: "ZStack(alignment: .topLeading) { Wallpaper(phase: phase).frame(width: 240, height: 160) }.frame(width: 240, height: 160).background(.card)", decls: "state phase = 0", animate: .update)
        morph.loomSetup = { setThemeWallpaper($0, patterned) }
        morph.perfLegacyUpdate = { root in (root.subviews.first as? BackgroundView)?.doAction() }
        morph.perfLoomUpdate = ["phase": .int(7)]
        out.append(morph)
        for (name, mode) in [("dock-light-pattern4", TableBackgroundMode.background(image: patternImage(), intensity: 50, colors: c4, rotation: nil, metadata: nil)), ("dock-light-gradient2", .gradient(colors: c2, rotation: 45))] {
            var v = LabVariant(name: name, size: dockSize, legacy: { dockLegacy($0, mode) }, loom: "ZStack(alignment: .topLeading) { Wallpaper().frame(width: \(Int(dockSize.width)), height: \(Int(dockSize.height))) HStack(spacing: 0) { ZStack {}.frame(width: \(Int(dockFrame.width)), height: \(Int(dockFrame.height))).backdrop(material: \"light\").cornerRadius(10).border(\"#ffffff33\", 1) }.padding(leading: \(Int(dockFrame.minX)), top: \(Int(dockFrame.minY))) }.frame(width: \(Int(dockSize.width)), height: \(Int(dockSize.height))).background(.card)")
            v.loomSetup = { setThemeWallpaper($0, mode) }
            out.append(v)
        }
        out.append(canvasVariant("wpc-gradient4", { .gradient(colors: c4, rotation: nil) }))
        out.append(canvasVariant("wpc-pattern4", { .background(image: patternImage(), intensity: 50, colors: c4, rotation: nil, metadata: nil) }))
        out.append(canvasVariant("wpc-gradient2", { .gradient(colors: c2, rotation: 200) }))
        out.append(canvasVariant("wpc-image", { .background(image: patternImage(), intensity: nil, colors: nil, rotation: nil, metadata: nil) }))
        out.append(canvasVariant("wpc-plain", { .plain }))
        return out
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = wallpaperVariants() + themeVariants() + tileVariants()
        out.append(LabVariant(name: "effect", size: size, legacy: { effect($0) }, loom: wrap(placed("ZStack {}.backdrop(material: \"window\")", effectFrame))))
        out.append(LabVariant(name: "effect-service", size: size, legacy: { effect($0, tint: NSColor.black.withAlphaComponent($0.dark ? 0.5 : 0.25)) }, loom: wrap(placed("ZStack {}.backdrop(material: \"window\", tint: color(light: \"#00000040\", dark: \"#00000080\"))", effectFrame))))
        var resize = LabVariant(name: "effect-resize", size: size, legacy: { effect($0, tint: NSColor.black.withAlphaComponent(0.25), radius: 10, masks: true) }, loom: wrap("HStack(spacing: 0) { ZStack {}.frame(width: w, height: 60).backdrop(material: \"window\", tint: color(.black, opacity: 0.25)).cornerRadius(10).animation(duration: 0.2, curve: \"easeOut\") }.padding(leading: 20, top: 20)"), decls: "state w = 200", animate: .update)
        resize.perfLegacyUpdate = { root in (root.subviews.first(where: { $0 is VisualEffect }) as? VisualEffect)?.change(size: NSSize(width: 140, height: 60), animated: true) }
        resize.perfLoomUpdate = ["w": .int(140)]
        out.append(resize)
        var resized = resize
        resized.name = "effect-resized"
        resized.animate = nil
        resized.inputs = [.act(legacy: { root in (root.subviews.first(where: { $0 is VisualEffect }) as? VisualEffect)?.change(size: NSSize(width: 140, height: 60), animated: true) }, loom: { v in
            guard let lv = v as? LoomView else { return }
            lv.runtime.set("w", .int(140))
            lv.updateNow()
        })]
        out.append(resized)
        var effectBare = LabVariant(name: "effect-bare", size: size, legacy: { effect($0, tint: NSColor.black.withAlphaComponent(0.25), radius: 10, masks: true, checker: false) }, loom: wrap(placed("ZStack {}.backdrop(material: \"window\", tint: tint).cornerRadius(10)", effectFrame), checker: false), decls: "state tint = \"black@0.25\"")
        effectBare.state = ["tint": .string("black@0.25")]
        effectBare.perfLegacyUpdate = { root in (root.subviews.first(where: { $0 is VisualEffect }) as? VisualEffect)?.bgColor = NSColor.black.withAlphaComponent(0.5) }
        effectBare.perfLegacyRevert = { root in (root.subviews.first(where: { $0 is VisualEffect }) as? VisualEffect)?.bgColor = NSColor.black.withAlphaComponent(0.25) }
        effectBare.perfLoomUpdate = ["tint": .string("black@0.5")]
        out.append(effectBare)
        out.append(LabVariant(name: "effect-mask", size: size, legacy: { env in
            let root = effect(env, tint: NSColor.black.withAlphaComponent(0.25))
            (root.subviews.first(where: { $0 is VisualEffect }) as? VisualEffect)?.maskContents = effectMask()
            return root
        }, loom: wrap(placed("ZStack {}.backdrop(material: \"window\", tint: color(.black, opacity: 0.25)).mask(image: \"effect.mask\")", effectFrame))))
        out.append(LabVariant(name: "effect-radius-masks", size: size, legacy: { effect($0, tint: NSColor.black.withAlphaComponent(0.25), radius: 10, masks: true) }, loom: wrap(placed("ZStack {}.backdrop(material: \"window\", tint: color(.black, opacity: 0.25)).cornerRadius(10)", effectFrame))))
        out.append(LabVariant(name: "effect-radius", size: size, legacy: { effect($0, tint: NSColor.black.withAlphaComponent(0.25), radius: 20) }, loom: wrap(placed("ZStack {}.backdrop(material: \"window\", tint: color(.black, opacity: 0.25)).cornerRadius(20)", effectFrame))))
        out.append(LabVariant(name: "effect-opacity", size: size, legacy: { effect($0, tint: NSColor.black.withAlphaComponent(0.5), radius: 20, opacity: 0.6) }, loom: wrap(placed("ZStack {}.backdrop(material: \"window\", tint: color(.black, opacity: 0.5)).cornerRadius(20).opacity(0.6)", effectFrame))))
        let directions: [(String, ShadowDirection, String)] = [
            ("v-true", .vertical(true), "bottom"),
            ("v-false", .vertical(false), "top"),
            ("h-true", .horizontal(true), "trailing"),
            ("h-false", .horizontal(false), "leading"),
        ]
        for (suffix, direction, edge) in directions {
            out.append(LabVariant(name: "shadow-\(suffix)", size: size, legacy: { shadow($0, direction: direction, color: { $0.palette.background }) }, loom: wrap(placed("EdgeShadow(color: \"card\", edge: \"\(edge)\")", shadowFrame))))
        }
        out.append(LabVariant(name: "shadow-black03", size: size, legacy: { shadow($0, direction: .vertical(true), color: { _ in NSColor.black.withAlphaComponent(0.3) }) }, loom: wrap(placed("EdgeShadow(color: color(.black, opacity: 0.3), edge: \"bottom\")", shadowFrame))))
        out.append(LabVariant(name: "shadow-card06", size: size, legacy: { shadow($0, direction: .vertical(true), color: { $0.palette.background.withAlphaComponent(0.6) }) }, loom: wrap(placed("EdgeShadow(color: color(.card, opacity: 0.6), edge: \"bottom\")", shadowFrame))))
        var bare = LabVariant(name: "shadow-bare", size: size, legacy: { shadow($0, direction: .vertical(true), color: { $0.palette.background }, checker: false) }, loom: wrap(placed("EdgeShadow(color: color, edge: \"bottom\")", shadowFrame), checker: false), decls: "state color = \"card\"")
        bare.perfLegacyUpdate = { root in (root.subviews.first as? ShadowView)?.shadowBackground = NSColor.black.withAlphaComponent(0.3) }
        let day = Runner.env(dark: false).palette.background
        bare.perfLegacyRevert = { root in (root.subviews.first as? ShadowView)?.shadowBackground = day }
        bare.perfLoomUpdate = ["color": .string("black@0.3")]
        bare.state = ["color": .string("card")]
        out.append(bare)
        return out
    }
}
