import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum CodeFieldsScene: LabScene {
    static let name = "codefield"
    static let summary = "TGUIKit CodeEntryControl (auth.code, auth.email, passkeys.setup_email) vs Loom CodeField (K-023 keyboard row, P-S-279-codeentry)"

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var control: CodeEntryControl?
    }

    static let keyCodes: [UInt16] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]

    static func width(_ count: Int) -> CGFloat { CGFloat(count * 48 + 12) }

    static func cells(_ root: NSView) -> [NSView] {
        guard let control = (root as? Host)?.control else { return [] }
        return control.subviews.compactMap { $0 as? CodeEntryControl.CodeEntryElement }
    }

    static func legacy(count: Int, code: String, locked: Bool, size: NSSize) -> (LabEnv) -> NSView {
        { env in
            _ = GlassScene.labTheme(env)
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            let control = CodeEntryControl(frame: .zero)
            control.setFrameSize(control.update(count: count))
            control.setFrameOrigin(NSPoint(x: 20, y: 20))
            host.addSubview(control)
            host.control = control
            control.updateLocalizationAndTheme(theme: GlassScene.labTheme(env))
            let elements = control.subviews.compactMap { $0 as? CodeEntryControl.CodeEntryElement }
            for (i, ch) in code.enumerated() where i < elements.count {
                if let d = ch.wholeNumberValue { elements[i].inputKey(keyCodes[d], animated: false) }
            }
            control.set(locked: locked, animated: false)
            control.layoutSubtreeIfNeeded()
            return host
        }
    }

    static func loom(count: Int, size: NSSize) -> String {
        "VStack(spacing: 0, alignment: .leading) { CodeField(count: \(count), code: $code).frame(width: \(Int(width(count))), height: 40).disabled(locked).id(\"c\") Spacer() }.padding(leading: 20, top: 20).frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func variant(_ name: String, count: Int = 5, code: String = "", locked: Bool = false) -> LabVariant {
        let size = NSSize(width: width(count) + 40, height: 80)
        return LabVariant(name: name, size: size, legacy: legacy(count: count, code: code, locked: locked, size: size), loom: loom(count: count, size: size), decls: "state code = \"\(code)\"\nstate locked = \(locked)")
    }

    static func loomView(_ root: NSView) -> LoomView? {
        root as? LoomView ?? root.subviews.compactMap { $0 as? LoomView }.first
    }

    static func event(_ code: UInt16, _ characters: String) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    static func focusLegacy(_ root: NSView, _ cell: Int) {
        let all = cells(root)
        guard cell < all.count else { return }
        root.window?.makeFirstResponder(all[cell])
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }

    static func focusLoom(_ root: NSView, _ cell: Int, filled: Int) {
        guard let view = loomView(root), view.focusField(id: "c"), let field = view.window?.firstResponder as? NSView else { return }
        for _ in 0..<max(0, filled - cell) {
            field.keyDown(with: event(123, ""))
        }
    }

    static func focused(_ v: LabVariant, cell: Int, filled: Int) -> LabVariant {
        var v = v
        v.inputs = [.act(legacy: { focusLegacy($0, cell) }, loom: { focusLoom($0, cell, filled: filled) })]
        return v
    }

    static func press(_ v: LabVariant, cell: Int, filled: Int, key: UInt16, characters: String) -> LabVariant {
        var v = focused(v, cell: cell, filled: filled)
        v.animate = .act(legacy: { root in
            root.window?.firstResponder.map { ($0 as? NSView)?.keyDown(with: event(key, characters)) }
        }, loom: { root in
            (loomView(root)?.window?.firstResponder as? NSView)?.keyDown(with: event(key, characters))
        })
        return v
    }

    static func shakingCell(_ v: LabVariant) -> LabVariant {
        var v = v
        v.animate = .act(legacy: { ($0 as? Host)?.control?.invoke() }, loom: { root in
            loomView(root)?.shake(id: "c", silent: true)
        })
        return v
    }

    static func relock(_ v: LabVariant) -> LabVariant {
        var v = focused(v, cell: 2, filled: 2)
        v.animate = .change
        v.legacyChange = { root in (root as? Host)?.control?.set(locked: true, animated: true) }
        v.loomChange = ["locked": .bool(true)]
        return v
    }

    static func refill(_ v: LabVariant, count: Int) -> LabVariant {
        var v = v
        let full = String((1...count).map { Character("\($0 % 10)") })
        v.perfLegacyUpdate = { root in
            let elements = (root as? Host)?.control?.subviews.compactMap { $0 as? CodeEntryControl.CodeEntryElement } ?? []
            for (i, e) in elements.enumerated() { e.inputKey(keyCodes[(i + 1) % 10], animated: true) }
            root.layoutSubtreeIfNeeded()
        }
        v.perfLegacyRevert = { root in
            let elements = (root as? Host)?.control?.subviews.compactMap { $0 as? CodeEntryControl.CodeEntryElement } ?? []
            for e in elements { e.inputKey(nil, animated: false) }
            root.layoutSubtreeIfNeeded()
        }
        v.perfLoomUpdate = ["code": .string(full)]
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("empty"),
            variant("empty-6", count: 6),
            variant("partial", code: "12"),
            variant("full", code: "90817"),
            variant("full-6", count: 6, code: "123456"),
            variant("locked", code: "90817", locked: true),
            focused(variant("focus-empty"), cell: 0, filled: 0),
            focused(variant("focus-next", code: "12"), cell: 2, filled: 2),
            focused(variant("focus-locked", code: "12", locked: true), cell: 2, filled: 2),
            press(variant("type", code: "12"), cell: 2, filled: 2, key: keyCodes[3], characters: "3"),
            press(variant("delete", code: "123"), cell: 2, filled: 3, key: 51, characters: "\u{7f}"),
            press(variant("tab", code: "12"), cell: 2, filled: 2, key: 48, characters: "\t"),
            shakingCell(focused(variant("shake-cell", code: "12"), cell: 0, filled: 2)),
            relock(variant("relock", code: "12")),
            refill(variant("refill"), count: 5),
            refill(variant("refill-6", count: 6), count: 6),
        ]
    }
}
