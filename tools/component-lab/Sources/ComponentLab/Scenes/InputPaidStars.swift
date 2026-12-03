import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputPaidStarsScene: LabScene {
    static let name = "inputpaidstars"
    static let summary = "The paid-message send button: a copy of ChatUI StarsSendActionView (accent capsule, star ImageView, price TextView) against chat.input.paidstars.loom (S-404)"

    static let width: CGFloat = 300
    static let height: CGFloat = 52

    static var docFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.paidstars.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: docFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nZStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static let star: CGImage? = {
        guard let image = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium)) else { return nil }
        return image.precomposed(.white)
    }()

    final class Legacy: Control {
        let text = TextView()
        let image = ImageView()

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(text)
            addSubview(image)
            text.userInteractionEnabled = false
            text.isSelectable = false
            image.isEventLess = true
        }

        required init?(coder: NSCoder) {
            fatalError()
        }

        func update(price: Int64, palette: ColorPalette) {
            backgroundColor = palette.accent
            scaleOnClick = true
            let layout = TextViewLayout(.initialize(string: price.prettyNumber, color: palette.underSelectedColor, font: .medium(.text)))
            layout.measure(width: .greatestFiniteMagnitude)
            text.update(layout)
            image.image = InputPaidStarsScene.star
            image.sizeToFit()
            let contentWidth = image.frame.width + 4 + text.frame.width
            setFrameSize(NSMakeSize(max(40, contentWidth + 16), 32))
            layer?.cornerRadius = frame.height / 2
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let contentWidth = image.frame.width + 4 + text.frame.width
            image.centerY(x: floorToScreenPixels(backingScaleFactor, (frame.width - contentWidth) / 2))
            text.centerY(x: image.frame.maxX + 4)
        }
    }

    final class Row: View {
        var buttons: [Legacy] = []
        var palette: ColorPalette?

        override var isFlipped: Bool { true }

        func apply(_ prices: [Int64]) {
            guard let palette else { return }
            while buttons.count > prices.count { buttons.removeLast().removeFromSuperview() }
            while buttons.count < prices.count {
                let button = Legacy(frame: .zero)
                addSubview(button)
                buttons.append(button)
            }
            var x: CGFloat = 10
            for (button, price) in zip(buttons, prices) {
                button.update(price: price, palette: palette)
                button.setFrameOrigin(NSMakePoint(x, 10))
                button.layout()
                x = button.frame.maxX + 12
            }
        }
    }

    final class Images: LoomImageSource {
        func handles(_ name: String) -> Bool { name == "chatPaidStars:star" }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(InputPaidStarsScene.star, false)
            return nil
        }
    }

    static func hex(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return "text" }
        func byte(_ value: CGFloat) -> Int { Int((max(0, min(1, value)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x%02x", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent), byte(rgb.alphaComponent))
    }

    static func record(_ price: Int64, _ palette: ColorPalette) -> Value {
        let layout = TextViewLayout(.initialize(string: price.prettyNumber, color: palette.underSelectedColor, font: .medium(.text)))
        layout.measure(width: .greatestFiniteMagnitude)
        let icon = star?.systemSize ?? .zero
        let content = icon.width + 4 + layout.layoutSize.width
        let size = NSMakeSize(max(40, content + 16), 32)
        let iconX = floorToScreenPixels(2, (size.width - content) / 2)
        return .record(LoomRecord([
            "price": .string(price.prettyNumber), "icon": .string("chatPaidStars:star"),
            "iconW": .double(Double(icon.width)), "iconH": .double(Double(icon.height)),
            "iconX": .double(Double(iconX)), "iconY": .double(Double(floorToScreenPixels(2, (size.height - icon.height) / 2))),
            "textX": .double(Double(iconX + icon.width + 4)), "textY": .double(Double(floorToScreenPixels(2, (size.height - layout.layoutSize.height) / 2))),
            "w": .double(Double(size.width)), "bg": .string(hex(palette.accent)), "fg": .string(hex(palette.underSelectedColor)),
        ]))
    }

    static func variant(_ name: String, _ price: Int64, update: Int64) -> LabVariant {
        let palette = whitePalette
        let body = "ZStack(alignment: .topLeading) {\n" + split.body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n    .margin(leading: 10, top: 10)\n}.frame(width: \(Int(width)), height: \(Int(height)))"
        var v = LabVariant(name: name, size: NSSize(width: width, height: height), legacy: { env in
            let view = Row(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.backgroundColor = env.palette.listBackground
            view.palette = env.palette
            view.apply([price])
            return view
        }, loom: body, decls: split.decls, state: ["p": record(price, palette)])
        v.perfLegacyUpdate = { ($0 as? Row)?.apply([update]) }
        v.perfLegacyRevert = { ($0 as? Row)?.apply([price]) }
        v.perfLoomUpdate = ["p": record(update, palette)]
        v.loomImages = Images()
        return v
    }

    static func variants() -> [LabVariant] {
        [variant("default", 25, update: 1_500), variant("thousands", 1_500, update: 250_000), variant("single", 1, update: 25)]
    }
}
