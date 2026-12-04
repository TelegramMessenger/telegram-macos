import AppKit
import ColorPalette
import LoomCore
import TGUIKit

enum ReplyKeyboardScene: LabScene {
    static let name = "replykeyboard"
    static let summary = "The chat input's bot keyboard: a copy of ChatUI ReplyMarkupNode (isInput, outer radius 16, InteractiveTextView buttons) against chat.input.keyboard.loom (S-404)"

    static let width: CGFloat = 380
    static let size = NSSize(width: 380, height: 106)

    struct Button {
        let title: String
        var style: String? = nil
    }

    static let rowsA: [[Button]] = [[Button(title: "1"), Button(title: "2"), Button(title: "3")], [Button(title: "Help"), Button(title: "Settings")], [Button(title: "Cancel")]]
    static let rowsB: [[Button]] = [[Button(title: "Yes"), Button(title: "No"), Button(title: "Maybe")], [Button(title: "Back"), Button(title: "Main menu")], [Button(title: "Close")]]
    static let styled: [[Button]] = [[Button(title: "Approve", style: "green"), Button(title: "Decline", style: "red")], [Button(title: "Continue", style: "accent")]]
    static let long: [[Button]] = [[Button(title: "A very long keyboard button title that has to be truncated in the middle"), Button(title: "Short")], [Button(title: "One"), Button(title: "Two"), Button(title: "Three"), Button(title: "Four"), Button(title: "Five")]]

    static var keyboardFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.keyboard.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: keyboardFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nVStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static func color(_ token: String, _ palette: ColorPalette) -> NSColor {
        switch token {
        case "green": return palette.greenUI
        case "red": return palette.redUI
        case "accent": return palette.accent
        default: return palette.grayForeground
        }
    }

    final class LegacyButton: Control {
        let textView = TextView()

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(textView)
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            layer?.masksToBounds = false
        }

        required init?(coder: NSCoder) { nil }

        func set(text: TextViewLayout) {
            textView.update(text)
            setFrameSize(text.layoutSize)
        }

        override func layout() {
            super.layout()
            textView.center()
        }
    }

    final class LegacyKeyboard: NSView {
        var palette: ColorPalette?
        override var isFlipped: Bool { true }

        func apply(_ rows: [[Button]]) {
            guard let palette else { return }
            let content = subviews.first ?? View(frame: bounds)
            if content.superview == nil { addSubview(content) }
            var layouts: [[(TextViewLayout, NSColor, CGFloat)]] = []
            for row in rows {
                let single = floorToScreenPixels(2, (width - 2 * CGFloat(row.count - 1)) / CGFloat(row.count))
                layouts.append(row.map { button in
                    let bg = color(button.style ?? "", palette)
                    let fg = button.style == nil ? palette.text : (bg.lightness > 0.8 ? NSColor(0x000000) : NSColor(0xffffff))
                    let attr = NSMutableAttributedString()
                    _ = attr.append(string: button.title, color: fg, font: .semibold(12))
                    let text = TextViewLayout(attr, maximumNumberOfLines: 1, truncationType: .middle, cutout: nil, alignment: .center, alwaysStaticItems: true)
                    text.measure(width: single - 8)
                    return (text, bg, single)
                })
            }
            let previous = content.subviews
            var views: [NSView] = []
            var y: CGFloat = 0
            for (r, row) in layouts.enumerated() {
                var x: CGFloat = 0
                for (j, item) in row.enumerated() {
                    let index = views.count
                    let view = index < previous.count ? (previous[index] as? LegacyButton ?? LegacyButton(frame: .zero)) : LegacyButton(frame: .zero)
                    view.scaleDownOnClick = true
                    view.set(text: item.0)
                    view.backgroundColor = item.1
                    let w = j == row.count - 1 ? width - x : item.2
                    view.frame = NSMakeRect(x, y, w, 34)
                    var corners: CACornerMask = []
                    if r == 0 && j == 0 { corners.insert(.layerMinXMinYCorner) }
                    if r == 0 && j == row.count - 1 { corners.insert(.layerMaxXMinYCorner) }
                    if r == layouts.count - 1 && j == 0 { corners.insert(.layerMinXMaxYCorner) }
                    if r == layouts.count - 1 && j == row.count - 1 { corners.insert(.layerMaxXMaxYCorner) }
                    view.layer?.cornerRadius = corners.isEmpty ? 0 : 16
                    view.layer?.masksToBounds = !corners.isEmpty
                    view.layer?.maskedCorners = corners.isEmpty ? [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner] : corners
                    view.textView.setNeedsDisplayLayer()
                    views.append(view)
                    x += w + 2
                }
                y += 36
            }
            if previous.count != views.count || !zip(previous, views).allSatisfy({ $0 === $1 }) {
                content.subviews = views
            }
            content.frame = NSMakeRect(0, 0, width, y - 2)
        }

        var width: CGFloat { ReplyKeyboardScene.width }
    }

    static func legacy(_ env: LabEnv, _ rows: [[Button]]) -> NSView {
        let view = LegacyKeyboard(frame: NSRect(origin: .zero, size: size))
        view.palette = env.palette
        view.wantsLayer = true
        view.layer?.backgroundColor = env.palette.listBackground.cgColor
        view.apply(rows)
        return view
    }

    static func value(_ rows: [[Button]]) -> Value {
        .list(rows.map { row in
            .list(row.map { button in
                let fg = button.style == nil ? "text" : "white"
                return .record(["title": .string(button.title), "bg": .string(button.style ?? "track"), "fg": .string(fg), "emoji": .string(""), "emojiSize": .double(16), "icon": .string(""), "iconWidth": .double(0), "iconHeight": .double(0)])
            })
        })
    }

    static func state(_ rows: [[Button]]) -> [String: Value] {
        ["kb": .record(["width": .double(Double(width)), "scale": .double(2), "radius": .double(16), "rows": value(rows)])]
    }

    static func variant(_ name: String, _ rows: [[Button]], update: [[Button]]? = nil) -> LabVariant {
        let height = CGFloat(rows.count) * 36 - 2
        var v = LabVariant(name: name, size: NSSize(width: width, height: height), legacy: { env in
            let view = legacy(env, rows)
            view.setFrameSize(NSSize(width: width, height: height))
            return view
        }, loom: split.body, decls: split.decls, state: state(rows))
        if let update {
            v.perfLegacyUpdate = { ($0 as? LegacyKeyboard)?.apply(update) }
            v.perfLegacyRevert = { ($0 as? LegacyKeyboard)?.apply(rows) }
            v.perfLoomUpdate = state(update)
        }
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("default", rowsA, update: rowsB),
            variant("styled", styled, update: rowsA.prefix(2).map { $0 }),
            variant("long", long, update: rowsA.prefix(2).map { $0 }),
        ]
    }
}
