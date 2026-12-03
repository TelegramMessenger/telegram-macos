import AppKit
import ColorPalette
import LoomCore
import TGUIKit

enum ButtonsScene: LabScene {
    static let name = "buttons"
    static let summary = "TGUIKit ImageButton / TextButton vs the prelude ImageButton / TextButton (K-003)"

    static let size = NSSize(width: 240, height: 64)
    static let center = CGPoint(x: 120, y: 32)

    static func host(_ button: Control, frame: NSRect) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        button.frame = frame
        container.addSubview(button)
        return container
    }

    static func imageButton(_ env: LabEnv, hover: NSColor? = nil, highlight: NSColor? = nil, radius: CGFloat = 0, scale: Bool = false, enabled: Bool = true, selected: Bool = false, hoverImage: String? = nil, highlightImage: String? = nil, autohighlight: Bool = false, highlightHovered: Bool = false) -> NSView {
        let b = ImageButton()
        b.autohighlight = autohighlight
        b.highlightHovered = highlightHovered
        if autohighlight || highlightHovered { b.style = ControlStyle(highlightColor: env.palette.redUI) }
        b.scaleOnClick = scale
        b.set(image: env.images.image("lab.plus.accent")!, for: .Normal)
        if let hoverImage { b.set(image: env.images.image(hoverImage)!, for: .Hover) }
        if let highlightImage { b.set(image: env.images.image(highlightImage)!, for: .Highlight) }
        if let hover { b.set(background: hover, for: .Hover) }
        if let highlight { b.set(background: highlight, for: .Highlight) }
        b.layer?.cornerRadius = radius
        b.isEnabled = enabled
        b.isSelected = selected
        return host(b, frame: NSRect(x: 100, y: 12, width: 40, height: 40))
    }

    static func textButton(_ env: LabEnv, filled: Bool, hover: NSColor? = nil, highlight: NSColor? = nil, scale: Bool = false, enabled: Bool = true, selected: Bool = false, image: Bool = false, fit: Bool = false, imageRight: Bool = false, width: CGFloat = 200, height: CGFloat = 40, highlightColor: NSColor? = nil, subtext: String? = nil, animates: Bool = false, textOffset: NSPoint = .zero) -> NSView {
        let b = TextButton()
        b.autohighlight = false
        b.animates = animates
        b.scaleOnClick = scale
        if imageRight { b.direction = .right }
        b.textOffset = textOffset
        b.set(font: filled ? .medium(13) : .normal(13), for: .Normal)
        b.set(color: filled ? env.palette.underSelectedColor : env.palette.accent, for: .Normal)
        if filled { b.set(background: env.palette.accent, for: .Normal) }
        if let hover { b.set(background: hover, for: .Hover) }
        if let highlight { b.set(background: highlight, for: .Highlight) }
        if image { b.set(image: env.images.image("lab.small.accent")!, for: .Normal) }
        if let highlightColor { b.set(color: highlightColor, for: .Highlight) }
        b.set(text: "Send Message", for: .Normal)
        if let subtext { b.set(subtext: subtext, for: .Normal) }
        b.isEnabled = enabled
        b.isSelected = selected
        if fit {
            b.sizeToFit(NSMakeSize(20, 10))
            let f = b.frame
            return host(b, frame: NSRect(x: 20, y: 16, width: f.width, height: f.height))
        }
        b.sizeToFit(.zero, NSMakeSize(width, height), thatFit: true)
        b.layer?.cornerRadius = filled ? 10 : 0
        return host(b, frame: NSRect(x: 20, y: 12, width: width, height: height))
    }

    static func setImage(_ root: NSView, _ name: String) {
        let palette = root.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? nightAccentPalette : dayClassicPalette
        guard let image = LabImages.draw(name, palette: palette) else { return }
        LabInputDriver.controls(root).forEach { ($0 as? ImageButton)?.set(image: image, for: .Normal) }
    }

    static func setTitle(_ root: NSView, _ title: String) {
        LabInputDriver.controls(root).forEach { ($0 as? TextButton)?.set(text: title, for: .Normal) }
    }

    static let imageDecl = "ImageButton(image: \"lab.plus.accent\", width: 40, height: 40"
    static let textDecl = "TextButton(title: \"Send Message\", width: 200, height: 40"
    static let filled = ", weight: \"medium\", color: \"accentText\", background: \"accent\", radius: 10"

    static func wrap(_ body: String, x: Int, y: Int) -> String {
        "ZStack(alignment: .topLeading) { HStack(spacing: 0) { \(body) }.padding(leading: \(x), top: \(y)) }.frame(width: 240, height: 64).background(.card)"
    }

    static func variants() -> [LabVariant] {
        let hover = "grayForeground", highlight = "highlight"
        var out: [LabVariant] = []
        out.append(LabVariant(name: "image", size: size, legacy: { imageButton($0, scale: true) }, loom: wrap(imageDecl + ", scale: 1.03)", x: 100, y: 12)))
        out.append(LabVariant(name: "image-hover", size: size, legacy: { imageButton($0, hover: $0.palette.grayForeground, radius: 20) }, loom: wrap(imageDecl + ", hover: \"\(hover)\", radius: 20)", x: 100, y: 12), inputs: [.hover(center)]))
        out.append(LabVariant(name: "image-highlight", size: size, legacy: { imageButton($0, hover: $0.palette.grayForeground, highlight: $0.palette.grayHighlight, radius: 20) }, loom: wrap(imageDecl + ", hover: \"\(hover)\", highlight: \"\(highlight)\", radius: 20)", x: 100, y: 12), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "image-disabled", size: size, legacy: { imageButton($0, hover: $0.palette.grayForeground, radius: 20, enabled: false) }, loom: wrap(imageDecl + ", hover: \"\(hover)\", radius: 20, enabled: false)", x: 100, y: 12), inputs: [.hover(center)]))
        out.append(LabVariant(name: "image-selected", size: size, legacy: { imageButton($0, highlight: $0.palette.grayHighlight, radius: 20, selected: true) }, loom: wrap(imageDecl + ", highlight: \"\(highlight)\", radius: 20, selected: true)", x: 100, y: 12)))
        out.append(LabVariant(name: "text-filled", size: size, legacy: { textButton($0, filled: true, scale: true) }, loom: wrap("TextButton(title: title, width: 200, height: 40" + filled + ", scale: 1.03)", x: 20, y: 12), decls: "state title = \"Send Message\"", animate: .press(center),
                              perfLegacyUpdate: { v in LabInputDriver.controls(v).forEach { ($0 as? TextButton)?.set(text: "Sent", for: .Normal) } }, perfLegacyRevert: { v in LabInputDriver.controls(v).forEach { ($0 as? TextButton)?.set(text: "Send Message", for: .Normal) } }, perfLoomUpdate: ["title": .string("Sent")]))
        out.append(LabVariant(name: "text-filled-press", size: size, legacy: { textButton($0, filled: true, scale: true) }, loom: wrap(textDecl + filled + ", scale: 1.03)", x: 20, y: 12), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "text-hover", size: size, legacy: { textButton($0, filled: false, hover: $0.palette.grayForeground) }, loom: wrap(textDecl + ", hover: \"\(hover)\")", x: 20, y: 12), inputs: [.hover(center)]))
        out.append(LabVariant(name: "text-highlight", size: size, legacy: { textButton($0, filled: false, hover: $0.palette.grayForeground, highlight: $0.palette.grayHighlight) }, loom: wrap(textDecl + ", hover: \"\(hover)\", highlight: \"\(highlight)\")", x: 20, y: 12), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "text-disabled", size: size, legacy: { textButton($0, filled: true, hover: $0.palette.grayForeground, enabled: false) }, loom: wrap(textDecl + filled + ", hover: \"\(hover)\", enabled: false)", x: 20, y: 12), inputs: [.hover(center)]))
        out.append(LabVariant(name: "text-selected", size: size, legacy: { textButton($0, filled: false, highlight: $0.palette.grayHighlight, selected: true) }, loom: wrap(textDecl + ", highlight: \"\(highlight)\", selected: true)", x: 20, y: 12)))
        out.append(LabVariant(name: "text-image", size: size, legacy: { textButton($0, filled: false, image: true) }, loom: wrap(textDecl + ", image: \"lab.small.accent\")", x: 20, y: 12)))
        out.append(LabVariant(name: "text-fit", size: size, legacy: { textButton($0, filled: false, fit: true) }, loom: wrap("TextButton(title: \"Send Message\", padH: 20, padV: 10)", x: 20, y: 16)))
        out.append(LabVariant(name: "text-image-odd", size: size, legacy: { textButton($0, filled: false, image: true, width: 201) }, loom: wrap("TextButton(title: \"Send Message\", width: 201, height: 40, image: \"lab.small.accent\")", x: 20, y: 12)))
        out.append(LabVariant(name: "text-image-h41", size: size, legacy: { textButton($0, filled: false, image: true, height: 41) }, loom: wrap("TextButton(title: \"Send Message\", width: 200, height: 41, image: \"lab.small.accent\")", x: 20, y: 12)))
        out.append(LabVariant(name: "text-image-right", size: size, legacy: { textButton($0, filled: false, image: true, imageRight: true) }, loom: wrap(textDecl + ", image: \"lab.small.accent\", imageRight: true)", x: 20, y: 12)))
        out.append(LabVariant(name: "text-image-right-odd", size: size, legacy: { textButton($0, filled: false, image: true, imageRight: true, width: 201, height: 41) }, loom: wrap("TextButton(title: \"Send Message\", width: 201, height: 41, image: \"lab.small.accent\", imageRight: true)", x: 20, y: 12)))
        out.append(LabVariant(name: "text-highlight-color", size: size, legacy: { textButton($0, filled: false, highlightColor: $0.palette.redUI) }, loom: wrap(textDecl + ", highlightColor: \"red\")", x: 20, y: 12), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "text-selected-color", size: size, legacy: { textButton($0, filled: false, highlight: $0.palette.grayHighlight, selected: true, highlightColor: $0.palette.redUI) }, loom: wrap(textDecl + ", highlight: \"\(highlight)\", selected: true, highlightColor: \"red\")", x: 20, y: 12)))
        out.append(LabVariant(name: "text-subtitle", size: size, legacy: { textButton($0, filled: true, subtext: "Starts in 2h 15m") }, loom: wrap(textDecl + filled + ", subtitle: \"Starts in 2h 15m\")", x: 20, y: 12)))
        out.append(LabVariant(name: "text-subtitle-odd", size: size, legacy: { textButton($0, filled: true, width: 201, height: 41, subtext: "Starts in 2h 5m") }, loom: wrap("TextButton(title: \"Send Message\", width: 201, height: 41" + filled + ", subtitle: \"Starts in 2h 5m\")", x: 20, y: 12)))
        out.append(LabVariant(name: "text-subtitle-image", size: size, legacy: { textButton($0, filled: false, image: true, height: 41, subtext: "Starts in 2h 15m") }, loom: wrap("TextButton(title: \"Send Message\", width: 200, height: 41, image: \"lab.small.accent\", subtitle: \"Starts in 2h 15m\")", x: 20, y: 12)))
        out.append(LabVariant(name: "text-filled-h41", size: size, legacy: { textButton($0, filled: true, width: 201, height: 41) }, loom: wrap("TextButton(title: \"Send Message\", width: 201, height: 41" + filled + ")", x: 20, y: 12)))
        out.append(LabVariant(name: "text-offset", size: size, legacy: { textButton($0, filled: false, textOffset: NSPoint(x: 0, y: 2)) }, loom: wrap(textDecl + ", textOffsetY: 2)", x: 20, y: 12)))
        out.append(LabVariant(name: "text-hover-animated", size: size, legacy: { textButton($0, filled: false, hover: $0.palette.grayForeground, animates: true) }, loom: wrap(textDecl + ", hover: \"\(hover)\").animation(0.25)", x: 20, y: 12), animate: .hover(center)))
        out.append(LabVariant(name: "image-hover-image", size: size, legacy: { imageButton($0, hoverImage: "lab.close.red") }, loom: wrap(imageDecl + ", hoverImage: \"lab.close.red\")", x: 100, y: 12), inputs: [.hover(center)]))
        out.append(LabVariant(name: "image-hover-image-anim", size: size, legacy: { imageButton($0, hoverImage: "lab.close.red") }, loom: wrap(imageDecl + ", hoverImage: \"lab.close.red\")", x: 100, y: 12), animate: .hover(center)))
        out.append(LabVariant(name: "image-highlight-image", size: size, legacy: { imageButton($0, hoverImage: "lab.close.red", highlightImage: "lab.more.red") }, loom: wrap(imageDecl + ", hoverImage: \"lab.close.red\", highlightImage: \"lab.more.red\")", x: 100, y: 12), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "image-highlight-image-release", size: size, legacy: { imageButton($0, hoverImage: "lab.close.red", highlightImage: "lab.more.red") }, loom: wrap(imageDecl + ", hoverImage: \"lab.close.red\", highlightImage: \"lab.more.red\")", x: 100, y: 12), inputs: [.hover(center), .press(center), .release(center)]))
        out.append(LabVariant(name: "image-highlight-image-leave", size: size, legacy: { imageButton($0, hoverImage: "lab.close.red", highlightImage: "lab.more.red") }, loom: wrap(imageDecl + ", hoverImage: \"lab.close.red\", highlightImage: \"lab.more.red\")", x: 100, y: 12), inputs: [.hover(center), .leave]))
        out.append(LabVariant(name: "image-selected-image", size: size, legacy: { imageButton($0, selected: true, highlightImage: "lab.more.red") }, loom: wrap(imageDecl + ", highlightImage: \"lab.more.red\", selected: true)", x: 100, y: 12), inputs: [.hover(center)]))
        out.append(LabVariant(name: "image-selected-disabled", size: size, legacy: { imageButton($0, highlight: $0.palette.grayHighlight, radius: 20, enabled: false, selected: true, highlightImage: "lab.more.red") }, loom: wrap(imageDecl + ", highlight: \"\(highlight)\", radius: 20, enabled: false, selected: true, highlightImage: \"lab.more.red\")", x: 100, y: 12)))
        out.append(LabVariant(name: "image-disabled-image", size: size, legacy: { imageButton($0, enabled: false, hoverImage: "lab.close.red") }, loom: wrap(imageDecl + ", enabled: false, hoverImage: \"lab.close.red\")", x: 100, y: 12), inputs: [.hover(center)]))
        out.append(LabVariant(name: "image-autohighlight", size: size, legacy: { imageButton($0, autohighlight: true) }, loom: wrap(imageDecl + ", tint: \"red\")", x: 100, y: 12), inputs: [.hover(center), .press(center)]))
        out.append(LabVariant(name: "image-autohighlight-anim", size: size, legacy: { imageButton($0, autohighlight: true) }, loom: wrap(imageDecl + ", tint: \"red\")", x: 100, y: 12), inputs: [.hover(center)], animate: .press(center)))
        out.append(LabVariant(name: "image-highlight-hovered", size: size, legacy: { imageButton($0, autohighlight: true, highlightHovered: true) }, loom: wrap(imageDecl + ", tint: \"red\", hoverTint: \"red\")", x: 100, y: 12), inputs: [.hover(center)]))
        out.append(LabVariant(name: "image-swap", size: size, legacy: { imageButton($0) }, loom: wrap("ImageButton(image: img, width: 40, height: 40)", x: 100, y: 12), decls: "state img = \"lab.plus.accent\"", animate: .change,
                              perfLegacyUpdate: { setImage($0, "lab.close.accent") }, perfLegacyRevert: { setImage($0, "lab.plus.accent") }, perfLoomUpdate: ["img": .string("lab.close.accent")],
                              legacyChange: { setImage($0, "lab.close.accent") }, loomChange: ["img": .string("lab.close.accent")]))
        out.append(LabVariant(name: "text-image-title", size: size, legacy: { textButton($0, filled: false, image: true) }, loom: wrap("TextButton(title: title, width: 200, height: 40, image: \"lab.small.accent\")", x: 20, y: 12), decls: "state title = \"Send Message\"",
                              perfLegacyUpdate: { setTitle($0, "Sent") }, perfLegacyRevert: { setTitle($0, "Send Message") }, perfLoomUpdate: ["title": .string("Sent")]))
        out.append(LabVariant(name: "image-press", size: size, legacy: { imageButton($0, scale: true) }, loom: wrap(imageDecl + ", scale: 1.03)", x: 100, y: 12), animate: .press(center)))
        out.append(LabVariant(name: "image-release", size: size, legacy: { imageButton($0, scale: true) }, loom: wrap(imageDecl + ", scale: 1.03)", x: 100, y: 12), inputs: [.hover(center), .press(center)], animate: .release(center)))
        return out
    }
}
