import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum ControlsScene: LabScene {
    static let name = "controls"
    static let summary = "TGUIKit SwitchView and SelectingControl vs the prelude Switch, Checkbox and Radio (K-013)"

    static let size = NSSize(width: 120, height: 48)
    static let switchFrame = NSRect(x: 38, y: 12, width: 44, height: 24)

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var switchView: SwitchView?
        var check: SelectingControl?
    }

    static func switchHost(_ env: LabEnv, on: Bool, enabled: Bool) -> NSView {
        let host = Host(frame: NSRect(origin: .zero, size: size))
        let v = SwitchView(frame: switchFrame)
        let p = env.palette
        v.presentation = SwitchViewAppearance(backgroundColor: p.background, stateOnColor: p.accent, stateOffColor: p.grayForeground, disabledColor: p.grayTransparent, borderColor: p.border)
        v.setIsOn(on, animated: false)
        v.isEnabled = enabled
        host.addSubview(v)
        host.switchView = v
        return host
    }

    static func checkHost(_ env: LabEnv, selected: Bool, selectedImage: String = "lab.check.accent") -> NSView {
        let host = Host(frame: NSRect(origin: .zero, size: size))
        let c = SelectingControl(unselectedImage: env.images.image("lab.ring")!, selectedImage: env.images.image(selectedImage)!, selected: selected)
        c.setFrameOrigin(NSPoint(x: floor((size.width - c.frame.width) / 2), y: floor((size.height - c.frame.height) / 2)))
        host.addSubview(c)
        host.check = c
        return host
    }

    static func wrap(_ body: String) -> String {
        "ZStack { \(body) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func mouse(_ type: NSEvent.EventType, _ view: NSView, _ p: NSPoint) -> NSEvent? {
        guard let window = view.window else { return nil }
        return NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    static func pressLegacy(_ root: NSView) {
        guard let s = (root as? Host)?.switchView, let e = mouse(.leftMouseDown, s, NSPoint(x: 22, y: 12)) else { return }
        s.mouseDown(with: e)
    }

    static func releaseLegacy(_ root: NSView) {
        guard let s = (root as? Host)?.switchView, let e = mouse(.leftMouseUp, s, NSPoint(x: -100, y: -100)) else { return }
        s.mouseUp(with: e)
    }

    static func pressLoom(_ view: LoomView) {
        guard let e = mouse(.leftMouseDown, view, NSPoint(x: switchFrame.midX, y: switchFrame.midY)) else { return }
        view.mouseDown(with: e)
    }

    static func releaseLoom(_ view: LoomView) {
        guard let e = mouse(.leftMouseUp, view, NSPoint(x: -100, y: -100)) else { return }
        view.mouseUp(with: e)
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        for (on, enabled) in [(false, true), (true, true), (false, false), (true, false)] {
            let name = "switch-\(on ? "on" : "off")\(enabled ? "" : "-disabled")"
            out.append(LabVariant(name: name, size: size, legacy: { switchHost($0, on: on, enabled: enabled) }, loom: wrap("Switch(on: \(on), enabled: \(enabled))")))
        }
        for on in [false, true] {
            var press = LabVariant(name: "switch-\(on ? "on" : "off")-pressed", size: size, legacy: { switchHost($0, on: on, enabled: true) }, loom: wrap("Switch(on: on).onTap { on = !on }"), decls: "state on = \(on)")
            press.inputs = [.change]
            press.legacyChange = pressLegacy
            press.loomAction = pressLoom
            out.append(press)
            var lift = LabVariant(name: "switch-\(on ? "on" : "off")-press-anim", size: size, legacy: { switchHost($0, on: on, enabled: true) }, loom: wrap("Switch(on: on).onTap { on = !on }"), decls: "state on = \(on)")
            lift.animate = .change
            lift.legacyChange = pressLegacy
            lift.loomAction = pressLoom
            out.append(lift)
        }
        for on in [false, true] {
            var toggle = LabVariant(name: "switch-turn-\(on ? "on" : "off")", size: size, legacy: { switchHost($0, on: !on, enabled: true) }, loom: wrap("Switch(on: on)"), decls: "state on = \(!on)")
            toggle.animate = .change
            toggle.legacyChange = { ($0 as? Host)?.switchView?.setIsOn(on, animated: true) }
            toggle.loomChange = ["on": .bool(on)]
            toggle.perfLegacyUpdate = { ($0 as? Host)?.switchView?.setIsOn(on, animated: true) }
            toggle.perfLoomUpdate = ["on": .bool(on)]
            out.append(toggle)
        }
        for selected in [false, true] {
            out.append(LabVariant(name: "check-\(selected ? "on" : "off")", size: size, legacy: { checkHost($0, selected: selected) }, loom: wrap("Checkbox(selected: \(selected), selectedImage: \"lab.check.accent\", unselectedImage: \"lab.ring\")")))
        }
        out.append(LabVariant(name: "radio-on", size: size, legacy: { checkHost($0, selected: true) }, loom: wrap("Radio(selected: true, selectedImage: \"lab.check.accent\", unselectedImage: \"lab.ring\")")))
        for selected in [true, false] {
            var anim = LabVariant(name: "check-\(selected ? "select" : "deselect")", size: size, legacy: { checkHost($0, selected: !selected) }, loom: wrap("Checkbox(selected: s, selectedImage: \"lab.check.accent\", unselectedImage: \"lab.ring\")"), decls: "state s = \(!selected)")
            anim.animate = .change
            anim.legacyChange = { ($0 as? Host)?.check?.set(selected: selected, animated: true) }
            anim.loomChange = ["s": .bool(selected)]
            anim.perfLegacyUpdate = { ($0 as? Host)?.check?.set(selected: selected, animated: true) }
            anim.perfLegacyRevert = { ($0 as? Host)?.check?.set(selected: !selected, animated: true) }
            anim.perfLoomUpdate = ["s": .bool(selected)]
            out.append(anim)
        }
        return out
    }
}
