import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum DatePickersScene: LabScene {
    static let name = "datepicker"
    static let summary = "TGUIKit DatePicker (DateSelectorModalController, ScheduleDatePickerView) vs the prelude DatePicker (K-018)"

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var picker: DatePicker<Int>?
    }

    static func legacy(_ title: String, width: CGFloat, height: CGFloat, size: NSSize, glass: Bool) -> (LabEnv) -> NSView {
        { env in
            _ = GlassScene.labTheme(env)
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            let picker = DatePicker<Int>(selected: DatePickerOption(name: title, value: 0))
            picker.frame = NSRect(x: 20, y: 20, width: width, height: height)
            host.addSubview(picker)
            host.picker = picker
            if !glass {
                picker.subviews.filter { $0 is LiquidGlassView }.forEach { $0.isHidden = true }
            }
            picker.layoutSubtreeIfNeeded()
            return host
        }
    }

    static func loom(width: CGFloat, height: CGFloat, size: NSSize, glass: Bool) -> String {
        "VStack(spacing: 0, alignment: .leading) { DatePicker(title: title, width: \(Int(width)), height: \(Int(height)), glass: \(glass)) Spacer() }.padding(leading: 20, top: 20).frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func variant(_ name: String, _ title: String, width: CGFloat = 124, height: CGFloat = 30, glass: Bool = true) -> LabVariant {
        let size = NSSize(width: width + 40, height: height + 40)
        let escaped = title.replacingOccurrences(of: "\"", with: "\\\"")
        return LabVariant(name: name, size: size, legacy: legacy(title, width: width, height: height, size: size, glass: glass), loom: loom(width: width, height: height, size: size, glass: glass), decls: "state title = \"\(escaped)\"")
    }

    static func retitle(_ v: LabVariant, to title: String) -> LabVariant {
        var v = v
        v.animate = .change
        v.legacyChange = { root in (root as? Host)?.picker?.selected = DatePickerOption(name: title, value: 1) }
        v.loomChange = ["title": .string(title)]
        v.perfLegacyUpdate = { root in
            (root as? Host)?.picker?.selected = DatePickerOption(name: title, value: 1)
            root.layoutSubtreeIfNeeded()
        }
        v.perfLegacyRevert = { root in
            (root as? Host)?.picker?.selected = DatePickerOption(name: "Today", value: 0)
            root.layoutSubtreeIfNeeded()
        }
        v.perfLoomUpdate = ["title": .string(title)]
        return v
    }

    static func pressed(_ v: LabVariant) -> LabVariant {
        var v = v
        v.inputs = [.hover(CGPoint(x: 60, y: 35)), .press(CGPoint(x: 60, y: 35))]
        return v
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        for glass in [true, false] {
            let s = glass ? "" : "-plain"
            out.append(variant("today\(s)", "Today", glass: glass))
            out.append(variant("tomorrow\(s)", "Tomorrow", glass: glass))
            out.append(variant("date\(s)", "Nov 23, 2026", glass: glass))
            out.append(variant("wide\(s)", "Mon, Nov 23", width: 135, glass: glass))
            out.append(variant("narrow\(s)", "Dec 31, 2026", width: 120, glass: glass))
            out.append(variant("long\(s)", "Wednesday, September 30, 2026", width: 120, glass: glass))
            out.append(pressed(variant("press\(s)", "Today", glass: glass)))
            out.append(retitle(variant("retitle\(s)", "Today", glass: glass), to: "Nov 24, 2026"))
        }
        return out
    }
}
