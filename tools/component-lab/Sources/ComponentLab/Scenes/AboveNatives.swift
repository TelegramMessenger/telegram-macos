import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum AboveNativesScene: LabScene {
    static let name = "abovenatives"
    static let summary = "A bottom panel over a native view: a TGUIKit view above the native (BuyPanel, the storage select panel) vs a Loom subtree with .aboveNatives() (E-175)"

    static let canvas = NSSize(width: 320, height: 200)
    static let nativeColor = NSColor(srgbRed: 0.24, green: 0.55, blue: 0.99, alpha: 1)

    final class Native: NSView, LoomNativeControl {
        var view: NSView { self }
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = AboveNativesScene.nativeColor.cgColor
        }
        required init?(coder: NSCoder) { fatalError() }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    final class Panel: NSView {
        override var isFlipped: Bool { true }
    }

    static func legacy(_ env: LabEnv, panel: Bool, badge: Bool) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: canvas))
        container.wantsLayer = true
        container.addSubview(Native(frame: NSRect(origin: .zero, size: canvas)))
        let bar = Panel(frame: NSRect(x: 0, y: canvas.height - 50, width: canvas.width, height: 50))
        bar.wantsLayer = true
        bar.layer?.backgroundColor = env.palette.background.cgColor
        let chip = NSView(frame: NSRect(x: 16, y: 9, width: 120, height: 32))
        chip.wantsLayer = true
        chip.layer?.backgroundColor = env.palette.text.cgColor
        chip.layer?.cornerRadius = 16
        bar.addSubview(chip)
        if badge { bar.addSubview(Native(frame: NSRect(x: canvas.width - 48, y: 9, width: 32, height: 32))) }
        bar.isHidden = !panel
        container.addSubview(bar)
        return container
    }

    static func loom(badge: Bool) -> String {
        let extra = badge ? "Media(\"lab:native\").frame(width: 32, height: 32)" : ""
        return """
        ZStack(alignment: .bottom) {
            Media("lab:native").fillWidth().fillHeight()
            if panel {
                HStack(spacing: 0) {
                    Rect().frame(width: 120, height: 32).background(.text).cornerRadius(16)
                    Spacer()
                    \(extra)
                }.padding(h: 16).frame(height: 50).fillWidth().background(.card).aboveNatives()
            }
        }.frame(width: \(Int(canvas.width)), height: \(Int(canvas.height)))
        """
    }

    static func setup(_ view: LoomView) {
        view.media = { _, _ in Native(frame: .zero) }
    }

    static func variants() -> [LabVariant] {
        let toggleLegacy: (NSView) -> Void = { root in root.subviews.compactMap { $0 as? Panel }.forEach { $0.isHidden.toggle() } }
        return [
            LabVariant(name: "panel", size: canvas, legacy: { legacy($0, panel: true, badge: false) }, loom: loom(badge: false), decls: "state panel = true",
                       perfLegacyUpdate: toggleLegacy, perfLegacyRevert: toggleLegacy, perfLoomUpdate: ["panel": .bool(false)], loomSetup: setup),
            LabVariant(name: "hidden", size: canvas, legacy: { legacy($0, panel: false, badge: false) }, loom: loom(badge: false), decls: "state panel = false",
                       perfLegacyUpdate: toggleLegacy, perfLegacyRevert: toggleLegacy, perfLoomUpdate: ["panel": .bool(true)], loomSetup: setup),
            LabVariant(name: "native-inside", size: canvas, legacy: { legacy($0, panel: true, badge: true) }, loom: loom(badge: true), decls: "state panel = true", loomSetup: setup),
        ]
    }
}
