import AppKit
import ColorPalette
import LoomCore
import TGUIKit

enum BadgesScene: LabScene {
    static let name = "badges"
    static let summary = "TGUIKit BadgeNode (count badges: a CG arc-clipped fill) against Loom capsules: .cornerRadius(height / 2, curve: \"drawn\"), and layer-* with a Core Animation corner (E-135)"

    static let canvas = NSSize(width: 160, height: 60)
    static let origin = NSPoint(x: 20, y: 20)

    struct Look {
        let name: String
        let text: String
        let font: NSFont
        let size: CGFloat
        let weight: String
        let fill: String
        let fillColor: (ColorPalette) -> NSColor
        var layerCorner = false
    }

    static func node(_ look: Look, palette: ColorPalette) -> BadgeNode {
        BadgeNode(.initialize(string: look.text, color: .white, font: look.font), look.fillColor(palette))
    }

    final class Holder: NSView {
        override var isFlipped: Bool { true }
        var node: BadgeNode?
    }

    static func legacy(_ env: LabEnv, _ look: Look) -> NSView {
        let container = Holder(frame: NSRect(origin: .zero, size: canvas))
        container.wantsLayer = true
        let badge = node(look, palette: env.palette)
        let view = View()
        view.setFrameSize(badge.size)
        view.setFrameOrigin(origin)
        badge.view = view
        container.node = badge
        container.addSubview(view)
        badge.setNeedDisplay()
        return container
    }

    static func loom(_ look: Look, size: NSSize) -> String {
        let w = Int(size.width), h = Int(size.height)
        let text = "Text(\"\(look.text)\").font(size: \(Int(look.size)), weight: .medium).color(\"#ffffff\").lineLimit(1).padding(h: 4)"
        let badge = "HStack(spacing: 0) { \(text) }.justify(.center).pixelCenter(\"round\").frame(minWidth: \(h), height: \(h)).background(.\(look.fill)).cornerRadius(\(h) / 2\(look.layerCorner ? "" : ", curve: \"drawn\""))"
        return "ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(badge) }.padding(leading: \(Int(origin.x)), top: \(Int(origin.y))) }.frame(width: \(Int(canvas.width)), height: \(Int(canvas.height))).background(.card)"
    }

    static func variants() -> [LabVariant] {
        let looks: [Look] = [
            Look(name: "empty-11", text: " ", font: .medium(11), size: 11, weight: "medium", fill: "accent", fillColor: { $0.accent }),
            Look(name: "one-11", text: "5", font: .medium(11), size: 11, weight: "medium", fill: "accent", fillColor: { $0.accent }),
            Look(name: "two-11", text: "12", font: .medium(11), size: 11, weight: "medium", fill: "accent", fillColor: { $0.accent }),
            Look(name: "three-11", text: "128", font: .medium(11), size: 11, weight: "medium", fill: "accent", fillColor: { $0.accent }),
            Look(name: "empty-12", text: " ", font: .medium(12), size: 12, weight: "medium", fill: "accent", fillColor: { $0.accent }),
            Look(name: "two-12", text: "12", font: .medium(12), size: 12, weight: "medium", fill: "accent", fillColor: { $0.accent }),
            Look(name: "folder-12", text: "3", font: .medium(12), size: 12, weight: "medium", fill: "accent", fillColor: { $0.accent }),
            Look(name: "wide-12", text: "1234", font: .medium(12), size: 12, weight: "medium", fill: "accent", fillColor: { $0.accent }),
            Look(name: "empty-13", text: " ", font: .medium(13), size: 13, weight: "medium", fill: "accent", fillColor: { $0.accent }),
            Look(name: "layer-empty-11", text: " ", font: .medium(11), size: 11, weight: "medium", fill: "accent", fillColor: { $0.accent }, layerCorner: true),
            Look(name: "layer-two-11", text: "12", font: .medium(11), size: 11, weight: "medium", fill: "accent", fillColor: { $0.accent }, layerCorner: true),
            Look(name: "red-two-11", text: "12", font: .medium(11), size: 11, weight: "medium", fill: "redUI", fillColor: { $0.redUI }),
        ]
        return looks.map { look in
            let size = node(look, palette: dayClassicPalette).size
            return LabVariant(name: look.name, size: canvas, legacy: { legacy($0, look) }, loom: loom(look, size: size))
        }
    }
}
