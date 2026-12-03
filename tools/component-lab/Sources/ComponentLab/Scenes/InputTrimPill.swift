import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputTrimPillScene: LabScene {
    static let name = "inputtrimpill"
    static let summary = "The paused recording's play pill content: a copy of ChatUI RecordingTrimScrubberView's play icon and duration (13 pt semibold digits at 0.7) laid out by layoutPlayPill, against chat.input.trimpill.loom (S-404)"

    static let width: CGFloat = 100
    static let height: CGFloat = 42

    static var docFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.trimpill.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: docFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nZStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static func icon(playing: Bool, color: NSColor) -> CGImage {
        generateImage(CGSize(width: 12, height: 12), rotatedContext: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(color.cgColor)
            if playing {
                ctx.fill(CGRect(x: 1, y: 1, width: 4, height: 10))
                ctx.fill(CGRect(x: 7, y: 1, width: 4, height: 10))
            } else {
                ctx.move(to: CGPoint(x: 1, y: 0))
                ctx.addLine(to: CGPoint(x: 1, y: 12))
                ctx.addLine(to: CGPoint(x: 11, y: 6))
                ctx.closePath()
                ctx.fillPath()
            }
        })!
    }

    struct Layout {
        let pill: NSSize
        let iconFrame: NSRect
        let textFrame: NSRect
        let collapsed: Bool
    }

    static func layout(text: TextViewLayout, gap: CGFloat) -> Layout {
        let icon = NSMakeSize(12, 12)
        let textSize = text.layoutSize
        let contentWidth = icon.width + 4 + textSize.width
        let expandedWidth = max(63, contentWidth + 12)
        let collapsed = gap < expandedWidth + 7
        let pillWidth = collapsed ? 27 : expandedWidth
        let iconY = floorToScreenPixels(2, (22 - icon.height) / 2)
        if collapsed {
            return Layout(pill: NSMakeSize(pillWidth, 22), iconFrame: NSMakeRect(floorToScreenPixels(2, (pillWidth - icon.width) / 2), iconY, 12, 12), textFrame: .zero, collapsed: true)
        }
        let contentX = floorToScreenPixels(2, (pillWidth - contentWidth) / 2)
        return Layout(pill: NSMakeSize(pillWidth, 22), iconFrame: NSMakeRect(contentX, iconY, 12, 12), textFrame: NSMakeRect(contentX + 16, floorToScreenPixels(2, (22 - textSize.height) / 2), textSize.width, textSize.height), collapsed: false)
    }

    static func textLayout(_ text: String, _ palette: ColorPalette) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: text, color: palette.text.withAlphaComponent(0.7), font: .digits(13, weight: .semibold)), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
    }

    final class Legacy: View {
        let icon = ImageView()
        let text = TextView()
        override var isFlipped: Bool { true }

        func apply(_ string: String, playing: Bool, gap: CGFloat, palette: ColorPalette) {
            if icon.superview == nil {
                addSubview(icon)
                addSubview(text)
            }
            let layout = InputTrimPillScene.textLayout(string, palette)
            text.update(layout)
            icon.image = InputTrimPillScene.icon(playing: playing, color: palette.text.withAlphaComponent(0.7))
            icon.sizeToFit()
            let l = InputTrimPillScene.layout(text: layout, gap: gap)
            icon.frame = l.iconFrame.offsetBy(dx: 10, dy: 10)
            text.frame = l.textFrame.offsetBy(dx: 10, dy: 10)
            text.isHidden = l.collapsed
        }
    }

    final class Images: LoomImageSource {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
        func handles(_ name: String) -> Bool { name.hasPrefix("chatTrim:") }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(image, false)
            return nil
        }
    }

    static func record(_ string: String, gap: CGFloat, palette: ColorPalette) -> Value {
        let l = layout(text: textLayout(string, palette), gap: gap)
        return .record(LoomRecord([
            "icon": .string("chatTrim:1"), "iconX": .double(Double(l.iconFrame.minX)), "iconY": .double(Double(l.iconFrame.minY)), "iconW": .double(12), "iconH": .double(12),
            "text": .string(string), "textX": .double(Double(l.textFrame.minX)), "textY": .double(Double(l.textFrame.minY)), "showText": .bool(!l.collapsed),
            "color": .string("#000000b3"), "w": .double(Double(l.pill.width)), "h": .double(22),
        ]))
    }

    static func variant(_ name: String, _ string: String, playing: Bool, gap: CGFloat, update: String) -> LabVariant {
        let body = "ZStack(alignment: .topLeading) {\n" + split.body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n    .margin(leading: 10, top: 10)\n}.frame(width: \(Int(width)), height: \(Int(height)))"
        var v = LabVariant(name: name, size: NSSize(width: width, height: height), legacy: { env in
            let view = Legacy(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.backgroundColor = env.palette.listBackground
            view.apply(string, playing: playing, gap: gap, palette: env.palette)
            return view
        }, loom: body, decls: split.decls, state: ["s": record(string, gap: gap, palette: whitePalette)])
        v.loomImages = Images(icon(playing: playing, color: whitePalette.text.withAlphaComponent(0.7)))
        v.perfLegacyUpdate = { ($0 as? Legacy)?.apply(update, playing: playing, gap: gap, palette: whitePalette) }
        v.perfLegacyRevert = { ($0 as? Legacy)?.apply(string, playing: playing, gap: gap, palette: whitePalette) }
        v.perfLoomUpdate = ["s": record(update, gap: gap, palette: whitePalette)]
        return v
    }

    static func variants() -> [LabVariant] {
        [variant("play", "0:07", playing: false, gap: 200, update: "0:06"), variant("pause", "0:03", playing: true, gap: 200, update: "0:04"), variant("collapsed", "0:07", playing: false, gap: 40, update: "0:06")]
    }
}
