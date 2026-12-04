import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum TimePickersScene: LabScene {
    static let name = "timepicker"
    static let summary = "TGUIKit TimePicker (app.date_picker, app.time_range_picker, ScheduleDatePickerView) vs Loom TimePicker (K-036)"

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var picker: TimePicker?
    }

    struct Time {
        var h: Int32
        var m: Int32
        var s: Int32?

        var option: TimePickerOption { TimePickerOption(hours: h, minutes: m, seconds: s) }
        var value: Value { .record(["hours": .int(Int(h)), "minutes": .int(Int(m)), "seconds": s.map { .int(Int($0)) } ?? .null]) }
        var literal: String { "[\"hours\": \(h), \"minutes\": \(m), \"seconds\": \(s.map { "\($0)" } ?? "nil")]" }
    }

    static func legacy(_ time: Time, width: CGFloat, size: NSSize, glass: Bool) -> (LabEnv) -> NSView {
        { env in
            _ = GlassScene.labTheme(env)
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            let picker = TimePicker(selected: time.option)
            picker.frame = NSRect(x: 20, y: 20, width: width, height: 30)
            host.addSubview(picker)
            host.picker = picker
            if !glass {
                picker.subviews.filter { $0 is LiquidGlassView }.forEach { $0.isHidden = true }
            }
            picker.layoutSubtreeIfNeeded()
            return host
        }
    }

    static func loom(width: CGFloat, size: NSSize, glass: Bool) -> String {
        "VStack(spacing: 0, alignment: .leading) { TimePicker(time: time).frame(width: \(Int(width)), height: 30)\(glass ? ".glass(radius: 16)" : "").id(\"t\") Spacer() }.padding(leading: 20, top: 20).frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func variant(_ name: String, _ time: Time, width: CGFloat, glass: Bool) -> LabVariant {
        let size = NSSize(width: width + 40, height: 70)
        return LabVariant(name: name, size: size, legacy: legacy(time, width: width, size: size, glass: glass), loom: loom(width: width, size: size, glass: glass), decls: "state time = \(time.literal)")
    }

    static func legacyFields(_ root: NSView) -> [NSView] {
        guard let picker = (root as? Host)?.picker else { return [] }
        return picker.subviews.filter { $0.acceptsFirstResponder && !($0 is TextView) && !($0 is LiquidGlassView) }.sorted { $0.frame.minX < $1.frame.minX }
    }

    static func focusLegacy(_ root: NSView, _ field: Int) {
        let fields = legacyFields(root)
        guard field < fields.count else { return }
        root.window?.makeFirstResponder(fields[field])
        fields.forEach { $0.needsDisplay = true; $0.displayIfNeeded() }
    }

    static func focusLoom(_ root: NSView, _ field: Int) {
        guard let view = root as? LoomView ?? root.subviews.compactMap({ $0 as? LoomView }).first, view.focusField(id: "t"), let picker = view.window?.firstResponder as? NSView else { return }
        for _ in 0..<field {
            picker.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!)
        }
    }

    static func focused(_ v: LabVariant, field: Int) -> LabVariant {
        var v = v
        v.inputs = [.act(legacy: { focusLegacy($0, field) }, loom: { focusLoom($0, field) })]
        return v
    }

    static func refocus(_ v: LabVariant, from: Int, to: Int) -> LabVariant {
        var v = focused(v, field: from)
        v.animate = .act(legacy: { focusLegacy($0, to) }, loom: { root in
            guard let view = root as? LoomView ?? root.subviews.compactMap({ $0 as? LoomView }).first, let picker = view.window?.firstResponder as? NSView else { return }
            for _ in 0..<((to - from + 3) % 3) {
                picker.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!)
            }
        })
        return v
    }

    static func shaking(_ v: LabVariant) -> LabVariant {
        var v = v
        v.animate = .act(legacy: { ($0 as? Host)?.picker?.shake(beep: false) }, loom: { root in
            (root as? LoomView ?? root.subviews.compactMap({ $0 as? LoomView }).first)?.shake(id: "t", silent: true)
        })
        return v
    }

    static func retime(_ v: LabVariant, from: Time, to: Time) -> LabVariant {
        var v = v
        v.animate = .change
        v.legacyChange = { root in (root as? Host)?.picker?.selected = to.option }
        v.loomChange = ["time": to.value]
        v.perfLegacyUpdate = { root in
            (root as? Host)?.picker?.selected = to.option
            root.layoutSubtreeIfNeeded()
        }
        v.perfLegacyRevert = { root in
            (root as? Host)?.picker?.selected = from.option
            root.layoutSubtreeIfNeeded()
        }
        v.perfLoomUpdate = ["time": to.value]
        return v
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        let morning = Time(h: 9, m: 5, s: nil)
        let seconds = Time(h: 10, m: 31, s: 15)
        for glass in [true, false] {
            let g = glass ? "" : "-plain"
            out.append(variant("schedule\(g)", morning, width: 120, glass: glass))
            out.append(variant("late\(g)", Time(h: 23, m: 59, s: nil), width: 120, glass: glass))
            out.append(variant("zero\(g)", Time(h: 0, m: 0, s: nil), width: 120, glass: glass))
            out.append(variant("range\(g)", morning, width: 115, glass: glass))
            out.append(variant("midnight\(g)", Time(h: 24, m: 0, s: nil), width: 115, glass: glass))
            out.append(variant("date\(g)", seconds, width: 135, glass: glass))
            out.append(variant("schedule-view\(g)", Time(h: 18, m: 0, s: 0), width: 124, glass: glass))
            out.append(focused(variant("focus-hours\(g)", morning, width: 120, glass: glass), field: 0))
            out.append(focused(variant("focus-minutes\(g)", morning, width: 120, glass: glass), field: 1))
            out.append(focused(variant("focus-seconds\(g)", seconds, width: 135, glass: glass), field: 2))
            out.append(focused(variant("focus-range\(g)", Time(h: 24, m: 0, s: nil), width: 115, glass: glass), field: 1))
            out.append(refocus(variant("refocus\(g)", seconds, width: 135, glass: glass), from: 0, to: 1))
            out.append(shaking(variant("shake\(g)", morning, width: 120, glass: glass)))
            out.append(retime(variant("retime\(g)", morning, width: 120, glass: glass), from: morning, to: Time(h: 18, m: 45, s: nil)))
            out.append(retime(variant("retime-seconds\(g)", seconds, width: 135, glass: glass), from: seconds, to: Time(h: 7, m: 8, s: 9)))
        }
        return out
    }
}
