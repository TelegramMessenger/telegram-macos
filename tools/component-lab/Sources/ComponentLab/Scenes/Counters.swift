import AppKit
import ColorPalette
import LoomCore
import TGUIKit

enum CountersScene: LabScene {
    static let name = "counters"
    static let summary = "Text(...).counter() (K-025): static-* against a TGUIKit TextView with the same monospaced-digit text; the change variants against DynamicCounterTextView for perf only (the morph is compared with WalletDigitRoll in digitmorph); CounterView"

    static let size = NSSize(width: 200, height: 48)

    final class Host: NSView {
        override var isFlipped: Bool { true }
        let counter = DynamicCounterTextView(frame: .zero)
        var make: (String) -> DynamicCounterTextView.Value = { _ in fatalError() }
        var reversed = false

        func set(_ text: String, animated: Bool) {
            let value = make(text)
            counter.update(value, animated: animated, reversed: reversed)
            counter.setFrameSize(value.size)
        }
    }

    struct Config {
        var font: (NSFont, String)
        var color: (ColorPalette) -> NSColor
        var token: String
        var count: ((String) -> String)? = nil
        var countLoom: String? = nil
        var kerned = false
        var reversed = false
    }

    static let normal12 = (NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), ".font(size: 12)")
    static let normal13 = (NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), ".font(size: 13)")
    static let normal15 = (NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .regular), ".font(size: 15)")

    static func legacy(_ env: LabEnv, _ c: Config, _ text: String) -> NSView {
        let host = Host(frame: NSRect(origin: .zero, size: size))
        let color = c.color(env.palette)
        host.make = { t in
            DynamicCounterTextView.make(for: t, count: c.count?(t) ?? t, font: c.font.0, textColor: color, width: .greatestFiniteMagnitude, kerned: c.kerned, rolling: false)
        }
        host.reversed = c.reversed
        host.counter.setFrameOrigin(NSPoint(x: 20, y: 14))
        host.addSubview(host.counter)
        host.set(text, animated: false)
        return host
    }

    static func plain(_ env: LabEnv, _ c: Config, _ text: String) -> NSView {
        let host = Host(frame: NSRect(origin: .zero, size: size))
        let layout = TextViewLayout(NSAttributedString.initialize(string: text, color: c.color(env.palette), font: c.font.0), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        let view = TextView()
        view.isSelectable = false
        view.update(layout, origin: NSPoint(x: 20, y: 14))
        host.addSubview(view)
        return host
    }

    static func still(_ name: String, _ c: Config, _ text: String) -> LabVariant {
        LabVariant(name: name, size: size, legacy: { plain($0, c, text) }, loom: loom(c), decls: "state t = \"\(text)\"\nstate n = \"\(c.count?(text) ?? text)\"")
    }

    static func loom(_ c: Config) -> String {
        var args: [String] = []
        if let count = c.countLoom { args.append("count: \(count)") }
        if c.kerned { args.append("kerned: true") }
        if c.reversed { args.append("reversed: true") }
        let text = "Text(t).counter(\(args.joined(separator: ", ")))\(c.font.1).foreground(.\(c.token))"
        return "ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(text) }.padding(leading: 20, top: 14) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func variant(_ name: String, _ c: Config, from: String, to: String? = nil, extraDecls: String = "", extraChange: [String: Value] = [:]) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: { legacy($0, c, from) }, loom: loom(c), decls: "state t = \"\(from)\"\n" + extraDecls)
        if let to = to {
            v.animate = .change
            v.legacyChange = { ($0 as? Host)?.set(to, animated: true) }
            var change = extraChange
            change["t"] = .string(to)
            v.loomChange = change
            v.perfLegacyUpdate = { ($0 as? Host)?.set(to, animated: true) }
            v.perfLoomUpdate = change
        }
        return v
    }

    static func variants() -> [LabVariant] {
        let gray = Config(font: normal12, color: { $0.grayText }, token: "secondary")
        let text = Config(font: normal13, color: { $0.text }, token: "text")
        var participants = Config(font: normal13, color: { $0.grayText }, token: "secondary")
        participants.count = { t in String(t.prefix { $0.isNumber }) }
        participants.countLoom = "n"
        var schedule = Config(font: normal15, color: { $0.text }, token: "text")
        schedule.reversed = true
        var kerned = Config(font: normal13, color: { $0.grayText }, token: "secondary")
        kerned.kerned = true
        var out: [LabVariant] = []
        out.append(still("static", gray, "1,234"))
        out.append(still("static-text", text, "Views 507"))
        out.append(still("static-kerned", kerned, "Typing 4,712"))
        out.append(still("static-count", participants, "13 participants"))
        out.append(variant("up", gray, from: "18", to: "19"))
        out.append(variant("down", gray, from: "19", to: "18"))
        out.append(variant("grow", text, from: "99", to: "100"))
        out.append(variant("shrink", text, from: "100", to: "99"))
        out.append(variant("count", participants, from: "12 participants", to: "13 participants", extraDecls: "state n = \"12\"", extraChange: ["n": .string("13")]))
        out.append(variant("reversed", schedule, from: "10:05", to: "10:04"))
        out.append(variant("kerned", kerned, from: "4,712", to: "4,713"))
        out.append(LabVariant(name: "counter-view", size: size, legacy: counterView, loom: "ZStack(alignment: .topLeading) { HStack(spacing: 4) { Image(\"lab.small.accent\") Text(\"1,204\").font(size: 12).foreground(.secondary).padding(top: 1, bottom: 1) }.padding(leading: 20, top: 15) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"))
        return out
    }

    static func counterView(_ env: LabEnv) -> NSView {
        let host = Host(frame: NSRect(origin: .zero, size: size))
        let view = CounterView(frame: .zero)
        let layout = TextViewLayout(.initialize(string: "1,204", color: env.palette.grayText, font: .systemFont(ofSize: 12)))
        layout.measure(width: .greatestFiniteMagnitude)
        view.update(layout, image: env.images.image("lab.small.accent")!)
        view.setFrameOrigin(NSPoint(x: 20, y: 16))
        host.addSubview(view)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        return host
    }
}
