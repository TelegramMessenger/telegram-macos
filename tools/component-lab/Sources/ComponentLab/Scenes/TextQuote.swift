import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum TextQuoteScene: LabScene {
    static let name = "textquote"
    static let summary = "Block quotes in text (E-216): TGUIKit TextViewLayout with TextInputAttributes.quote (inset lines, tinted block, accent bar, quote icon) against Text(spans:) with a quote span"

    static let width: CGFloat = 260
    static let height: CGFloat = 200

    struct Part {
        let text: String
        let quoted: Bool
    }

    static let secondary = NSColor(srgbRed: 1, green: 0.584, blue: 0, alpha: 1)

    static func registerIcon() {
        guard NSImage(named: "Icon_Quote") == nil, let image = NSImage(contentsOf: LabImages.repo.appendingPathComponent("Telegram-Mac/Assets.xcassets/Icon_Quote.imageset/ic_quote_10@2x.png")), let rep = image.representations.first else { return }
        image.size = NSSize(width: CGFloat(rep.pixelsWide) / 2, height: CGFloat(rep.pixelsHigh) / 2)
        image.setName("Icon_Quote")
    }

    final class Legacy: View {
        let text = TextView()
        override var isFlipped: Bool { true }

        func apply(_ parts: [Part], lines: Int32, dashed: Bool, palette: ColorPalette) {
            let string = NSMutableAttributedString()
            for part in parts {
                var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: palette.text]
                if part.quoted {
                    attrs[TextInputAttributes.quote] = TextViewBlockQuoteData(id: 1, colors: dashed ? PeerNameColors.Colors(main: palette.accent, secondary: TextQuoteScene.secondary, tertiary: nil) : PeerNameColors.Colors(main: palette.accent))
                }
                string.append(NSAttributedString(string: part.text, attributes: attrs))
            }
            let layout = TextViewLayout(string, maximumNumberOfLines: lines, truncationType: .end, alignment: .left)
            layout.measure(width: TextQuoteScene.width - 20)
            text.update(layout)
            text.backgroundColor = .clear
            if text.superview == nil {
                addSubview(text)
            }
            text.setFrameOrigin(NSMakePoint(10, 10))
        }
    }

    static func spans(_ parts: [Part], dashed: Bool) -> String {
        let quote = dashed ? "[\"id\": \"1\", \"color\": \"accent\", \"secondary\": \"#ff9500\", \"icon\": \"icon.quote\"]" : "[\"id\": \"1\", \"color\": \"accent\", \"icon\": \"icon.quote\"]"
        let items = parts.map { part -> String in
            let text = part.text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
            return part.quoted ? "[\"text\": \"\(text)\", \"quote\": \(quote)]" : "[\"text\": \"\(text)\"]"
        }
        return "[" + items.joined(separator: ", ") + "]"
    }

    static func variant(_ name: String, _ parts: [Part], lines: Int32 = 0, dashed: Bool = false) -> LabVariant {
        let limit = lines > 0 ? ".lineLimit(\(lines))" : ""
        let body = "ZStack(alignment: .topLeading) {\n    Text(spans: \(spans(parts, dashed: dashed))).font(size: 13).color(.text)\(limit).frame(maxWidth: \(Int(width - 20))).margin(leading: 10, top: 10)\n}.frame(width: \(Int(width)), height: \(Int(height)))"
        var v = LabVariant(name: name, size: NSSize(width: width, height: height), legacy: { env in
            let view = Legacy(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.backgroundColor = env.palette.listBackground
            view.apply(parts, lines: lines, dashed: dashed, palette: env.palette)
            return view
        }, loom: body)
        v.prepare = { registerIcon() }
        v.perfLegacyUpdate = { ($0 as? Legacy)?.apply(parts + [Part(text: "!", quoted: false)], lines: lines, dashed: dashed, palette: whitePalette) }
        v.perfLegacyRevert = { ($0 as? Legacy)?.apply(parts, lines: lines, dashed: dashed, palette: whitePalette) }
        return v
    }

    static let multi = [Part(text: "Before the quote\n", quoted: false), Part(text: "A quoted paragraph that is long enough to wrap onto a few lines inside the block", quoted: true), Part(text: "\nAfter the quote", quoted: false)]

    static func variants() -> [LabVariant] {
        [
            variant("multi", multi),
            variant("only", [Part(text: "Just one quoted line", quoted: true)]),
            variant("dashed", multi, dashed: true),
            variant("single", [Part(text: "A quote truncated to one line in the reply panel, which is long", quoted: true)], lines: 1),
        ]
    }
}
