import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputSlowModeScene: LabScene {
    static let name = "inputslowmode"
    static let summary = "The slow-mode timer of the send button: a copy of ChatUI ChatInputSendButton.slowModeTimeout (TextButton, 13 pt monospaced, grayIcon, 20 pt wider than the text) against chat.input.slowmode.loom (S-404)"

    static let height: CGFloat = 60

    static var docFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.slowmode.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: docFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nZStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static let font = NSFont.normalMonospaced(.text)

    final class Legacy: View {
        let button = TextButton()
        override var isFlipped: Bool { true }

        func apply(_ text: String, palette: ColorPalette) {
            button.set(text: text, for: .Normal)
            button.set(font: InputSlowModeScene.font, for: .Normal)
            button.autoSizeToFit = false
            button.sizeToFit(NSMakeSize(20, 0), NSMakeSize(0, 40), thatFit: false)
            button.set(background: .clear, for: .Normal)
            button.set(color: palette.grayIcon, for: .Normal)
            if button.superview == nil {
                addSubview(button)
            }
            let width = max(40, button.frame.width)
            button.frame = NSMakeRect(10, 10, width, 40)
            button.updateLayout()
        }
    }

    static func record(_ text: String, _ palette: ColorPalette) -> (Value, CGFloat) {
        let layout = TextViewLayout(.initialize(string: text, color: .black, font: font), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        layout.measure(width: .greatestFiniteMagnitude)
        let size = layout.layoutSize
        let width = max(40, size.width + 20)
        return (.record(LoomRecord([
            "text": .string(text), "color": .string("grayIcon"),
            "x": .double(Double(round((width - size.width) / 2))), "y": .double(Double(floor((40 - size.height) / 2))),
            "w": .double(Double(width)), "h": .double(40),
        ])), width)
    }

    static func variant(_ name: String, _ text: String, update: String) -> LabVariant {
        let (state, width) = record(text, whitePalette)
        let canvas = width + 20
        let body = "ZStack(alignment: .topLeading) {\n" + split.body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n    .margin(leading: 10, top: 10)\n}.frame(width: \(Int(ceil(canvas))), height: \(Int(height)))"
        var v = LabVariant(name: name, size: NSSize(width: ceil(canvas), height: height), legacy: { env in
            let view = Legacy(frame: NSRect(x: 0, y: 0, width: ceil(canvas), height: height))
            view.backgroundColor = env.palette.listBackground
            view.apply(text, palette: env.palette)
            return view
        }, loom: body, decls: split.decls, state: ["s": state])
        v.perfLegacyUpdate = { ($0 as? Legacy)?.apply(update, palette: whitePalette) }
        v.perfLegacyRevert = { ($0 as? Legacy)?.apply(text, palette: whitePalette) }
        v.perfLoomUpdate = ["s": record(update, whitePalette).0]
        return v
    }

    static func variants() -> [LabVariant] {
        [variant("short", "0:42", update: "0:41"), variant("long", "12:42:07", update: "12:42:06"), variant("narrow", "5", update: "4")]
    }
}
