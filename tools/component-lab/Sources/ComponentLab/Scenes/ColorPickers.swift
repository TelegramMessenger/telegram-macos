import AppKit
import LoomCore
import LoomUI

enum ColorPickersScene: LabScene {
    static let name = "colorpicker"
    static let summary = "Loom ColorPicker (settings.accent_color, wallpaper.preview): colours, drag, tap and brightness gestures, recolour; the legacy side is an empty view"

    static func legacy(size: NSSize) -> (LabEnv) -> NSView {
        { _ in NSView(frame: NSRect(origin: .zero, size: size)) }
    }

    static func hexColor(_ hex: String) -> NSColor {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0xffffff
        return NSColor(deviceRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    static func loom(size: NSSize) -> String {
        "VStack(spacing: 0, alignment: .leading) { ColorPicker(color: color).frame(width: \(Int(size.width)), height: \(Int(size.height))).id(\"p\").onChange { color = newValue } }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.background)"
    }

    static func variant(_ name: String, _ hex: String, size: NSSize = NSSize(width: 350, height: 122)) -> LabVariant {
        LabVariant(name: name, size: size, legacy: legacy(size: size), loom: loom(size: size), decls: "state color = \"\(hex)\"")
    }

    static func loomPicker(_ root: NSView) -> LoomColorPickerView? {
        func find(_ v: NSView) -> LoomColorPickerView? {
            if let p = v as? LoomColorPickerView { return p }
            for s in v.subviews { if let p = find(s) { return p } }
            return nil
        }
        return find(root)
    }

    static func mouse(_ type: NSEvent.EventType, _ view: NSView, _ p: CGPoint) -> NSEvent? {
        guard let window = view.window else { return nil }
        let inWindow = view.convert(p, to: nil)
        return NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    static func gesture(_ view: NSView, _ points: [CGPoint]) {
        guard let first = points.first, let last = points.last else { return }
        LabMouseLocation.install()
        LabMouseLocation.point = view.convert(first, to: nil)
        defer { LabMouseLocation.point = nil }
        if let e = mouse(.leftMouseDown, view, first) { view.mouseDown(with: e) }
        for p in points.dropFirst() { if let e = mouse(.leftMouseDragged, view, p) { view.mouseDragged(with: e) } }
        if let e = mouse(.leftMouseUp, view, last) { view.mouseUp(with: e) }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
    }

    static func dragged(_ v: LabVariant, _ points: [CGPoint]) -> LabVariant {
        var v = v
        v.inputs = [.act(legacy: { _ in }, loom: { root in
            guard let picker = loomPicker(root) else { return }
            gesture(picker, points)
        })]
        return v
    }

    static func allPickers(_ root: NSView) -> [LoomColorPickerView] {
        var out: [LoomColorPickerView] = []
        func visit(_ v: NSView) {
            if let p = v as? LoomColorPickerView { out.append(p) } else { v.subviews.forEach(visit) }
        }
        visit(root)
        return out
    }

    static func dragPerf(_ v: LabVariant, _ points: [CGPoint]) -> LabVariant {
        var v = dragged(v, points)
        v.perfLoomAction = { lv in
            for picker in allPickers(lv) { gesture(picker, points) }
            lv.window?.displayIfNeeded()
        }
        return v
    }

    static func recolor(_ v: LabVariant, to: String) -> LabVariant {
        var v = v
        v.animate = .change
        v.loomChange = ["color": .string(to)]
        v.perfLoomUpdate = ["color": .string(to)]
        return v
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        let colors: [(String, String)] = [("accent", "#2481cc"), ("red", "#ff0000"), ("white", "#ffffff"), ("black", "#000000"), ("gray", "#808080"), ("dim", "#3a2a10"), ("pastel", "#c0e8ff"), ("magenta", "#ff00aa"), ("bubble", "#effdde")]
        for (name, hex) in colors {
            out.append(variant(name, hex))
        }
        out.append(variant("wallpaper", "#2481cc", size: NSSize(width: 380, height: 130)))
        out.append(variant("wallpaper-dim", "#20304a", size: NSSize(width: 380, height: 130)))
        out.append(variant("narrow", "#ff8800", size: NSSize(width: 260, height: 122)))
        out.append(dragged(variant("drag-plane", "#2481cc"), [CGPoint(x: 60, y: 20), CGPoint(x: 120, y: 40), CGPoint(x: 210, y: 55)]))
        out.append(dragged(variant("drag-corner", "#2481cc"), [CGPoint(x: 300, y: 70), CGPoint(x: 349, y: 2)]))
        out.append(dragged(variant("drag-outside", "#2481cc"), [CGPoint(x: 100, y: 30), CGPoint(x: -40, y: 140)]))
        out.append(dragged(variant("tap-plane", "#ff0000"), [CGPoint(x: 175, y: 41)]))
        out.append(dragged(variant("drag-brightness", "#2481cc"), [CGPoint(x: 100, y: 97), CGPoint(x: 220, y: 97)]))
        out.append(dragged(variant("brightness-end", "#2481cc"), [CGPoint(x: 100, y: 97), CGPoint(x: 400, y: 97)]))
        out.append(dragged(variant("brightness-knob", "#2481cc"), [CGPoint(x: 90, y: 80), CGPoint(x: 30, y: 80)]))
        out.append(dragged(variant("brightness-back", "#2481cc"), [CGPoint(x: 100, y: 97), CGPoint(x: 400, y: 97), CGPoint(x: 150, y: 100), CGPoint(x: 160, y: 10)]))
        let sweep = (0...24).map { CGPoint(x: 20 + CGFloat($0) * 13, y: 10 + CGFloat($0 % 7) * 9) }
        out.append(dragPerf(variant("perf-drag", "#2481cc"), sweep))
        out.append(dragPerf(variant("perf-brightness", "#2481cc"), (0...24).map { CGPoint(x: 50 + CGFloat($0) * 10, y: 97) }))
        out.append(recolor(variant("recolor", "#2481cc"), to: "#ff6a00"))
        out.append(recolor(variant("recolor-dim", "#2481cc"), to: "#402010"))
        return out
    }
}

enum LabMouseLocation {
    static var point: CGPoint?
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        guard let original = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.mouseLocationOutsideOfEventStream)),
              let replacement = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.lab_mouseLocationOutsideOfEventStream)) else { return }
        method_exchangeImplementations(original, replacement)
    }
}

extension NSWindow {
    @objc func lab_mouseLocationOutsideOfEventStream() -> NSPoint {
        LabMouseLocation.point ?? lab_mouseLocationOutsideOfEventStream()
    }
}
