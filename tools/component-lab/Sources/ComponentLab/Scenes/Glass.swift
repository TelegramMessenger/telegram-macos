import AppKit
import ColorPalette
import LoomCore
import TGUIKit
import LoomUI

enum GlassScene: LabScene {
    static let name = "glass"
    static let summary = "TGUIKit LiquidGlassView / ImageButton.setGlassEffect vs Loom .glass(...) (K-004)"

    static let size = NSSize(width: 240, height: 96)
    static let stripes: [String] = ["#ff2d55", "#ffffff", "#007aff", "#ffffff", "#34c759", "#000000", "#ffcc00", "#ffffff", "#ff2d55", "#5856d6", "#ffffff", "#000000"]

    static func color(_ hex: String) -> NSColor {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    static func labTheme(_ env: LabEnv) -> PresentationTheme {
        LabGlass.theme(env)
    }

    static func backdrop() -> LabCanvas {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        for (i, hex) in stripes.enumerated() {
            let v = NSView(frame: NSRect(x: CGFloat(i) * 20, y: 0, width: 20, height: size.height))
            v.wantsLayer = true
            v.layer?.backgroundColor = color(hex).cgColor
            container.addSubview(v)
        }
        return container
    }

    static func liquid(_ env: LabEnv, frame: NSRect, radius: CGFloat, tintAlpha: CGFloat = 0.3, force: LiquidGlassAppearance? = nil, tint: NSColor? = nil, shadow: Bool = true) -> NSView {
        let theme = labTheme(env)
        let container = backdrop()
        let glass = LiquidGlassView(frame: frame, cornerRadius: radius, hasShadow: shadow, hasBorder: true, tintAlpha: tintAlpha, forceAppearance: force, customTint: tint)
        container.addSubview(glass)
        glass.updateLocalizationAndTheme(theme: theme)
        glass.updateLayout(size: frame.size, transition: .immediate)
        return container
    }

    static func giftTile(_ env: LabEnv) -> NSView {
        let theme = labTheme(env)
        let container = LabCanvas(frame: NSRect(x: 0, y: 0, width: 240, height: 150))
        container.wantsLayer = true
        container.layer?.backgroundColor = color("#efeff3").cgColor
        let glass = LiquidGlassView(frame: NSRect(x: 50, y: 8, width: 133, height: 135), cornerRadius: 16, hasShadow: false, forceAppearance: .forceLight)
        glass.customTint = NSColor.white.withAlphaComponent(0.5)
        container.addSubview(glass)
        glass.updateLocalizationAndTheme(theme: theme)
        glass.updateLayout(size: glass.frame.size, transition: .immediate)
        return container
    }

    static func glassButton(_ env: LabEnv) -> NSView {
        let theme = labTheme(env)
        let container = backdrop()
        let b = ImageButton()
        b.set(image: env.images.image("lab.plus.accent")!, for: .Normal)
        b.frame = NSRect(x: 100, y: 28, width: 40, height: 40)
        b.setGlassEffect()
        container.addSubview(b)
        b.updateLocalizationAndTheme(theme: theme)
        b.needsLayout = true
        b.layoutSubtreeIfNeeded()
        return container
    }

    static func mouse(_ type: NSEvent.EventType, _ view: NSView, _ p: CGPoint) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    static func loomView(_ v: NSView) -> LoomView? {
        if let l = v as? LoomView { return l }
        for s in v.subviews { if let l = loomView(s) { return l } }
        return nil
    }

    static func mouseInput(_ type: NSEvent.EventType, _ points: [CGPoint], first: NSEvent.EventType? = nil, control: CGPoint? = nil) -> LabInput {
        .act(legacy: { root in
            guard let c = LabInputDriver.legacyControl(root, at: control ?? points[0]) else { return }
            for (i, p) in points.enumerated() {
                guard let e = mouse(i == 0 ? (first ?? type) : type, root, p) else { continue }
                switch e.type {
                case .leftMouseDown: c.mouseDown(with: e)
                case .leftMouseDragged: c.mouseDragged(with: e)
                default: c.mouseUp(with: e)
                }
            }
        }, loom: { v in
            guard let lv = loomView(v) else { return }
            for (i, p) in points.enumerated() {
                guard let e = mouse(i == 0 ? (first ?? type) : type, lv, p) else { continue }
                switch e.type {
                case .leftMouseDown: lv.mouseDown(with: e)
                case .leftMouseDragged: lv.mouseDragged(with: e)
                default: lv.mouseUp(with: e)
                }
            }
        })
    }

    static func wrap(_ body: String) -> String {
        let s = stripes.map { "VStack {}.frame(width: 20, height: 96).background(\"\($0)\")" }.joined(separator: " ")
        return "ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(s) } \(body) }.frame(width: 240, height: 96).background(.card)"
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        let pill = NSRect(x: 20, y: 24, width: 200, height: 48)
        let pillLoom = "HStack(spacing: 0) { ZStack {}.frame(width: 200, height: 48).glass(radius: 20) }.padding(leading: 20, top: 24)"
        out.append(LabVariant(name: "glass", size: size, legacy: { liquid($0, frame: pill, radius: 20) }, loom: wrap(pillLoom)))
        out.append(LabVariant(name: "glass-tint04", size: size, legacy: { liquid($0, frame: pill, radius: 20, tintAlpha: 0.4) }, loom: wrap("HStack(spacing: 0) { ZStack {}.frame(width: 200, height: 48).glass(radius: 20, tintAlpha: 0.4) }.padding(leading: 20, top: 24)")))
        out.append(LabVariant(name: "glass-dark", size: size, legacy: { liquid($0, frame: pill, radius: 20, force: .forceDark) }, loom: wrap("HStack(spacing: 0) { ZStack {}.frame(width: 200, height: 48).glass(radius: 20, appearance: \"dark\") }.padding(leading: 20, top: 24)")))
        out.append(LabVariant(name: "glass-custom-tint", size: size, legacy: { liquid($0, frame: pill, radius: 15, tint: $0.palette.accent.withAlphaComponent(0.3)) }, loom: wrap("HStack(spacing: 0) { ZStack {}.frame(width: 200, height: 48).glass(radius: 15, tint: \"accent@0.3\") }.padding(leading: 20, top: 24)")))
        out.append(LabVariant(name: "glass-card", size: size, legacy: { liquid($0, frame: NSRect(x: 30, y: 8, width: 180, height: 80), radius: 10) }, loom: wrap("HStack(spacing: 0) { ZStack {}.frame(width: 180, height: 80).glass(radius: 10) }.padding(leading: 30, top: 8)")))
        out.append(LabVariant(name: "glass-gift-tile", size: NSSize(width: 240, height: 150), legacy: { giftTile($0) }, loom: "ZStack(alignment: .topLeading) { HStack(spacing: 0) { ZStack {}.frame(width: 133, height: 135).glass(radius: 16, tint: \"#ffffff80\", appearance: \"light\") }.padding(leading: 50, top: 8) }.frame(width: 240, height: 150).background(\"#efeff3\")"))
        out.append(LabVariant(name: "glass-button", size: size, legacy: { glassButton($0) }, loom: wrap("HStack(spacing: 0) { ZStack { Image(\"lab.plus.accent\") }.frame(width: 40, height: 40).glass(radius: 999) }.padding(leading: 100, top: 28)")))
        let button = wrap("HStack(spacing: 0) { ZStack { Image(\"lab.plus.accent\") }.frame(width: 40, height: 40).glass(radius: 999, interactive: true).onTap { } }.padding(leading: 100, top: 28)")
        let c = CGPoint(x: 120, y: 48)
        let drags: [(String, CGPoint)] = [("right", CGPoint(x: 150, y: 52)), ("left", CGPoint(x: 90, y: 44)), ("up", CGPoint(x: 116, y: 20)), ("down", CGPoint(x: 124, y: 76))]
        out.append(LabVariant(name: "glass-button-interactive", size: size, legacy: { glassButton($0) }, loom: button))
        out.append(LabVariant(name: "glass-button-pressed", size: size, legacy: { glassButton($0) }, loom: button, inputs: [mouseInput(.leftMouseDown, [c]), .act(legacy: { _ in pump(1.5) }, loom: { _ in pump(1.5) })]))
        for (name, to) in drags {
            out.append(LabVariant(name: "glass-button-stretch-\(name)", size: size, legacy: { glassButton($0) }, loom: button, inputs: [mouseInput(.leftMouseDragged, [c, to], first: .leftMouseDown)]))
            out.append(LabVariant(name: "glass-button-drag-\(name)", size: size, legacy: { glassButton($0) }, loom: button, animate: mouseInput(.leftMouseDragged, [c, to], first: .leftMouseDown)))
            out.append(LabVariant(name: "glass-button-stretch-\(name)-release", size: size, legacy: { glassButton($0) }, loom: button, inputs: [mouseInput(.leftMouseDragged, [c, to], first: .leftMouseDown)], animate: mouseInput(.leftMouseUp, [to], control: c)))
        }
        out.append(LabVariant(name: "glass-button-lift", size: size, legacy: { glassButton($0) }, loom: button, animate: mouseInput(.leftMouseDown, [c])))
        out.append(LabVariant(name: "glass-button-release", size: size, legacy: { glassButton($0) }, loom: button, inputs: [mouseInput(.leftMouseDown, [c]), .act(legacy: { _ in pump(1.5) }, loom: { _ in pump(1.5) })], animate: mouseInput(.leftMouseUp, [c])))
        let liquid = out.map { v -> LabVariant in
            var v = v
            v.prepare = { System.liquidGlass = true; System.blurEnabled = true }
            return v
        }
        var modes: [LabVariant] = []
        for (suffix, glass, blur) in [("blur", false, true), ("solid", false, false)] {
            for base in liquid where ["glass", "glass-dark", "glass-custom-tint", "glass-card", "glass-button-interactive", "glass-button-pressed", "glass-button-stretch-right"].contains(base.name) {
                var v = base
                v.name = "\(base.name)-\(suffix)"
                v.prepare = { System.liquidGlass = glass; System.blurEnabled = blur }
                modes.append(v)
            }
        }
        let all = liquid + modes
        guard ProcessInfo.processInfo.environment["GLASS_LL"] != nil else { return all }
        return all.map { v in
            var v = v
            guard let make = v.legacy else { return v }
            v.loomWrap = { _, env in make(env) }
            return v
        }
    }
}
