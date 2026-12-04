import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputChipsScene: LabScene {
    static let name = "inputchips"
    static let summary = "The chip row above an agent chat's input: a copy of ChatUI ChatInputChipsView (attach ImageButton, ChipView controls) against chat.input.chips.loom (S-404)"

    static let width: CGFloat = 380
    static let height: CGFloat = 38

    struct Chip {
        let title: String
        let symbol: String?
        let isOn: Bool
        let toggle: Bool
    }

    static let chipsA = [Chip(title: "Think", symbol: "sparkles", isOn: true, toggle: true), Chip(title: "Search", symbol: "globe", isOn: false, toggle: true), Chip(title: "Model", symbol: nil, isOn: false, toggle: false)]
    static let chipsB = [Chip(title: "Think", symbol: "sparkles", isOn: false, toggle: true), Chip(title: "Search", symbol: "globe", isOn: true, toggle: true), Chip(title: "Fast model", symbol: "cpu", isOn: false, toggle: false)]

    static var chipsFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.chips.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: chipsFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nHStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static let attach: CGImage = {
        let ctx = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setStrokeColor(CGColor(srgbRed: 0.4, green: 0.4, blue: 0.45, alpha: 1))
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: CGRect(x: 8, y: 8, width: 24, height: 24))
        return ctx.makeImage()!
    }()

    static func symbol(_ name: String, color: NSColor) -> CGImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium)) else { return nil }
        return image.precomposed(color)
    }

    static func colors(_ chip: Chip, _ palette: ColorPalette) -> (fg: NSColor, base: NSColor) {
        (chip.isOn ? palette.accent : palette.text, chip.isOn ? palette.accent : palette.grayText)
    }

    final class ChipView: Control {
        let textView = TextView()
        let iconView = ImageView()

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            scaleOnClick = true
            layer?.cornerRadius = 14
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            addSubview(iconView)
            addSubview(textView)
            set(handler: { _ in }, for: .SingleClick)
        }

        required convenience init?(coder: NSCoder) { nil }

        func update(_ chip: Chip, palette: ColorPalette) {
            let (fg, base) = colors(chip, palette)
            let layout = TextViewLayout(.initialize(string: chip.title, color: fg, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end)
            layout.measure(width: 180)
            textView.update(layout)
            iconView.image = chip.symbol.flatMap { symbol($0, color: fg) }
            iconView.sizeToFit()
            iconView.isHidden = iconView.image == nil
            let iconWidth = iconView.isHidden ? 0 : iconView.frame.width + 6
            setFrameSize(NSMakeSize(12 + iconWidth + layout.layoutSize.width + 12, 28))
            backgroundColor = base.withAlphaComponent(0.12)
            if !chip.toggle {
                contextMenu = { ContextMenu() }
            }
            needsLayout = true
        }

        override func layout() {
            super.layout()
            var x: CGFloat = 12
            if !iconView.isHidden {
                iconView.setFrameOrigin(NSMakePoint(x, floor((frame.height - iconView.frame.height) / 2)))
                x += iconView.frame.width + 6
            }
            textView.setFrameOrigin(NSMakePoint(x, floor((frame.height - textView.frame.height) / 2)))
        }
    }

    final class Legacy: View {
        let attachButton = ImageButton()
        var chipViews: [ChipView] = []
        var palette: ColorPalette?

        func apply(_ chips: [Chip]) {
            guard let palette else { return }
            if attachButton.superview == nil {
                attachButton.scaleOnClick = true
                attachButton.set(image: InputChipsScene.attach, for: .Normal)
                attachButton.sizeToFit(NSZeroSize, NSMakeSize(32, 32), thatFit: true)
                attachButton.contextMenu = { ContextMenu() }
                addSubview(attachButton)
            }
            while chipViews.count > chips.count { chipViews.removeLast().removeFromSuperview() }
            while chipViews.count < chips.count {
                let view = ChipView(frame: .zero)
                addSubview(view)
                chipViews.append(view)
            }
            for (view, chip) in zip(chipViews, chips) { view.update(chip, palette: palette) }
            attachButton.setFrameOrigin(NSMakePoint(2, floor((frame.height - attachButton.frame.height) / 2)))
            var x = attachButton.frame.maxX + 4
            for view in chipViews {
                view.setFrameOrigin(NSMakePoint(x, floor((frame.height - view.frame.height) / 2)))
                view.layout()
                x = view.frame.maxX + 6
            }
        }
    }

    final class Images: LoomImageSource {
        let palette: ColorPalette
        init(_ palette: ColorPalette) { self.palette = palette }
        func handles(_ name: String) -> Bool { name.hasPrefix("chatChips:") }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.hasPrefix("chatChips:attach") {
                update(attach, false)
            } else {
                let parts = name.split(separator: ":")
                let on = parts.last == "on"
                update(symbol(String(parts[2]), color: on ? palette.accent : palette.text), false)
            }
            return nil
        }
    }

    static func hex(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return "text" }
        func byte(_ value: CGFloat) -> Int { Int((max(0, min(1, value)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x%02x", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent), byte(rgb.alphaComponent))
    }

    static func state(_ chips: [Chip], _ palette: ColorPalette) -> [String: Value] {
        let records: [Value] = chips.enumerated().map { i, chip in
            let (fg, base) = colors(chip, palette)
            let image = chip.symbol.flatMap { symbol($0, color: fg) }
            let size = image?.systemSize ?? .zero
            let layout = TextViewLayout(.initialize(string: chip.title, color: fg, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end)
            layout.measure(width: 180)
            return .record(LoomRecord([
                "id": .string("\(i)"), "title": .string(chip.title), "fg": .string(hex(fg)), "bg": .string(hex(base.withAlphaComponent(0.12))), "hover": .string(hex(base.withAlphaComponent(0.2))),
                "icon": .string(chip.symbol.map { "chatChips:sym:\($0):\(chip.isOn ? "on" : "off")" } ?? ""), "iconW": .double(Double(size.width)), "iconH": .double(Double(size.height)),
                "iconY": .double(Double(floor((28 - size.height) / 2))), "textY": .double(Double(floor((28 - layout.layoutSize.height) / 2))), "toggle": .bool(chip.toggle),
            ]))
        }
        let a = attach.backingSize
        return ["c": .record(LoomRecord([
            "attach": .string("chatChips:attach"), "attachW": .double(Double(a.width)), "attachH": .double(Double(a.height)),
            "attachX": .double(Double((32 - a.width) / 2)), "attachY": .double(Double((32 - a.height) / 2)), "attachLabel": .string("Attach"), "chips": .list(records),
        ]))]
    }

    static func variants() -> [LabVariant] {
        let palette = whitePalette
        var v = LabVariant(name: "default", size: NSSize(width: width, height: height), legacy: { env in
            let view = Legacy(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.backgroundColor = env.palette.listBackground
            view.palette = env.palette
            view.apply(chipsA)
            return view
        }, loom: split.body, decls: split.decls, state: state(chipsA, palette))
        v.perfLegacyUpdate = { ($0 as? Legacy)?.apply(chipsB) }
        v.perfLegacyRevert = { ($0 as? Legacy)?.apply(chipsA) }
        v.perfLoomUpdate = state(chipsB, palette)
        v.loomImages = Images(palette)
        return [v]
    }
}
