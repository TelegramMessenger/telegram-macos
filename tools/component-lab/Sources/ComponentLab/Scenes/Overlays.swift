import AppKit
import ColorPalette
import LoomCore
import TGUIKit

enum OverlaysScene: LabScene {
    static let name = "overlay"
    static let summary = "TGUIKit OverlayControl, FlippableView and LayerBackedView vs the prelude Overlay, ZStack alignment and Scene3D (K-022)"

    static let size = NSSize(width: 300, height: 50)
    static let center = CGPoint(x: 150, y: 25)

    struct Colors {
        var hover: KeyPath<ColorPalette, NSColor>? = nil
        var highlight: KeyPath<ColorPalette, NSColor>? = nil
        var hoverToken = ""
        var highlightToken = ""
    }

    static func row(_ env: LabEnv, _ colors: Colors, content: Bool, enabled: Bool = true, animates: Bool = false) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        if content {
            let layout = TextViewLayout(NSAttributedString.initialize(string: "English", color: env.palette.text, font: .medium(13)), maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            let text = TextView()
            text.update(layout, origin: NSPoint(x: 20, y: 16))
            container.addSubview(text)
            let image = ImageView(frame: NSRect(x: 256, y: 13, width: 24, height: 24))
            image.image = env.images.image("lab.plus.accent")
            container.addSubview(image)
        }
        let overlay = OverlayControl(frame: container.bounds)
        if let hover = colors.hover { overlay.set(background: env.palette[keyPath: hover], for: .Hover) }
        if let highlight = colors.highlight { overlay.set(background: env.palette[keyPath: highlight], for: .Highlight) }
        overlay.isEnabled = enabled
        overlay.animates = animates
        container.addSubview(overlay)
        return container
    }

    static func loomRow(_ colors: Colors, content: Bool, enabled: Bool = true, animated: Bool = false, width: String = "300") -> String {
        var args: [String] = []
        if !colors.hoverToken.isEmpty { args.append("hover: \"\(colors.hoverToken)\"") }
        if !colors.highlightToken.isEmpty { args.append("highlight: \"\(colors.highlightToken)\"") }
        if animated { args.append("animated: true") }
        if !enabled { args.append("enabled: false") }
        let body = content ? "VStack(alignment: .leading, spacing: 0) { Text(\"English\").font(size: 13, weight: \"medium\") }.padding(leading: 20, top: 16) VStack(spacing: 0) { Image(\"lab.plus.accent\") }.padding(leading: 256, top: 13) " : ""
        let row = "ZStack(alignment: .topLeading) { \(body)Overlay(\(args.joined(separator: ", "))).onTap { emit(\"tap\") } }"
        if width == "300" { return row + ".frame(width: 300, height: 50).background(.card)" }
        return "ZStack(alignment: .topLeading) { \(row).frame(width: \(width), height: 50) }.frame(width: 300, height: 50).background(.card)"
    }

    static func resize(_ width: CGFloat) -> (NSView) -> Void {
        { v in LabInputDriver.controls(v).forEach { $0.setFrameSize(NSSize(width: width, height: 50)) } }
    }

    static func flippable(_ env: LabEnv, flip: Bool) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        let view = FlippableView(frame: container.bounds)
        view.flip = flip
        let child = View(frame: NSRect(x: 20, y: 10, width: 40, height: 20))
        child.backgroundColor = env.palette.accent
        view.addSubview(child)
        container.addSubview(view)
        return container
    }

    static let cardSize = NSSize(width: 300, height: 120)

    static func cardFace(_ env: LabEnv, angle: CGFloat) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: cardSize))
        container.wantsLayer = true
        let scene = LayerBackedView()
        scene.frame = NSRect(x: 90, y: 20, width: 120, height: 80)
        scene.layer?.masksToBounds = false
        scene._anchorPoint = NSMakePoint(0.5, 0.5)
        var perspective = CATransform3DIdentity
        perspective.m34 = -1.0 / 650.0
        scene._sublayerTransform = perspective
        let face = LayerBackedView()
        face.frame = scene.bounds
        face.layer?.isDoubleSided = false
        face.layer?.masksToBounds = true
        face.layer?.cornerRadius = 10
        face.layer?.backgroundColor = env.palette.accent.cgColor
        face._anchorPoint = NSMakePoint(0.5, 0.5)
        face._transformation = CATransform3DMakeRotation(angle * .pi / 180, 0, 1, 0)
        scene.addSubview(face)
        container.addSubview(scene)
        return container
    }

    static func loomCard(_ angle: Int) -> String {
        "ZStack(alignment: .topLeading) { VStack(spacing: 0) { Scene3D(perspective: 650) { Rect().background(.accent).cornerRadius(10).hardEdges().rotation3D(\(angle), axis: \"y\", perspective: 0) }.frame(width: 120, height: 80) }.padding(leading: 90, top: 20) }.frame(width: 300, height: 120).background(.card)"
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        let none = Colors()
        let hover = Colors(hover: \.grayForeground, hoverToken: "grayForeground")
        let highlight = Colors(highlight: \.grayTransparent, highlightToken: "disabledTrack")
        let both = Colors(hover: \.grayForeground, highlight: \.grayHighlight, hoverToken: "grayForeground", highlightToken: "highlight")
        out.append(LabVariant(name: "plain", size: size, legacy: { row($0, none, content: true) }, loom: loomRow(none, content: true)))
        out.append(LabVariant(name: "plain-press", size: size, legacy: { row($0, none, content: true) }, loom: loomRow(none, content: true), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "hover", size: size, legacy: { row($0, hover, content: true) }, loom: loomRow(hover, content: true), inputs: [.hover(center)]))
        out.append(LabVariant(name: "highlight", size: size, legacy: { row($0, highlight, content: true) }, loom: loomRow(highlight, content: true), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "highlight-release", size: size, legacy: { row($0, highlight, content: true) }, loom: loomRow(highlight, content: true), inputs: [.hover(center), .press(center), .release(center)]))
        out.append(LabVariant(name: "both-hover", size: size, legacy: { row($0, both, content: true) }, loom: loomRow(both, content: true), inputs: [.hover(center)]))
        out.append(LabVariant(name: "both-press", size: size, legacy: { row($0, both, content: true) }, loom: loomRow(both, content: true), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "disabled", size: size, legacy: { row($0, both, content: true, enabled: false) }, loom: loomRow(both, content: true, enabled: false), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "animated-hover", size: size, legacy: { row($0, both, content: true, animates: true) }, loom: loomRow(both, content: true, animated: true), animate: .hover(center)))
        out.append(LabVariant(name: "animated-leave", size: size, legacy: { row($0, both, content: true, animates: true) }, loom: loomRow(both, content: true, animated: true), inputs: [.hover(center)], animate: .leave))
        out.append(LabVariant(name: "row", size: size, legacy: { row($0, highlight, content: true) }, loom: loomRow(highlight, content: true, width: "w"), decls: "state w = 300",
                              perfLegacyUpdate: resize(260), perfLegacyRevert: resize(300), perfLoomUpdate: ["w": .int(260)]))
        out.append(LabVariant(name: "bare", size: size, legacy: { row($0, both, content: false) }, loom: loomRow(both, content: false, width: "w"), decls: "state w = 300",
                              perfLegacyUpdate: resize(260), perfLegacyRevert: resize(300), perfLoomUpdate: ["w": .int(260)]))
        out.append(LabVariant(name: "flip-false", size: size, legacy: { flippable($0, flip: false) }, loom: "ZStack(alignment: .bottomLeading) { VStack(spacing: 0) { Rect().background(.accent).frame(width: 40, height: 20) }.padding(leading: 20, bottom: 10) }.frame(width: 300, height: 50).background(.card)"))
        out.append(LabVariant(name: "flip-true", size: size, legacy: { flippable($0, flip: true) }, loom: "ZStack(alignment: .topLeading) { VStack(spacing: 0) { Rect().background(.accent).frame(width: 40, height: 20) }.padding(leading: 20, top: 10) }.frame(width: 300, height: 50).background(.card)"))
        for angle in [0, 30, 60] {
            out.append(LabVariant(name: "card-\(angle)", size: cardSize, legacy: { cardFace($0, angle: CGFloat(angle)) }, loom: loomCard(angle)))
        }
        return out
    }
}
