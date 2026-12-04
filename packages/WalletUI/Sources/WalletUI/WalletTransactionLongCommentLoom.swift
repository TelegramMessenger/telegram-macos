import Cocoa
import CoreText
import Localization
import LoomCore
import LoomUI
import TGUIKit
import TelegramTheme

let walletTransactionBubblePrefix = "walletTransaction:bubble:"

private func walletTransactionBubbleHex(_ color: NSColor) -> String {
    guard let rgb = color.usingColorSpace(.deviceRGB) else { return "000000ff" }
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    rgb.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    let components = [red, green, blue, alpha].map { Int((min(max($0, 0), 1) * 255).rounded()) }
    return components.map { String(format: "%02x", $0) }.joined()
}

private func walletTransactionBubbleColor(_ hex: Substring) -> NSColor? {
    guard hex.count == 8, let value = UInt32(hex, radix: 16) else { return nil }
    return NSColor(
        deviceRed: CGFloat((value >> 24) & 0xff) / 255,
        green: CGFloat((value >> 16) & 0xff) / 255,
        blue: CGFloat((value >> 8) & 0xff) / 255,
        alpha: CGFloat(value & 0xff) / 255
    )
}

func walletTransactionBubbleName(incoming: Bool) -> String {
    let colors = theme.colors
    return "\(walletTransactionBubblePrefix)\(incoming ? "in" : "out"):\(colors.isDark ? "d" : "l")-\(walletTransactionBubbleHex(colors.background))-\(walletTransactionBubbleHex(colors.text))"
}

func walletTransactionBubbleImage(name: String, size: CGSize, scale: CGFloat) -> CGImage? {
    guard size.width > 0, size.height > 0, name.hasPrefix(walletTransactionBubblePrefix) else { return nil }
    let parts = name.dropFirst(walletTransactionBubblePrefix.count).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2 else { return nil }
    let colors = parts[1].split(separator: "-", omittingEmptySubsequences: false)
    guard colors.count == 3, let background = walletTransactionBubbleColor(colors[1]), let text = walletTransactionBubbleColor(colors[2]) else { return nil }
    let parameters = WalletSendCommentBackgroundView.Parameters(
        size: size,
        scale: scale,
        incoming: parts[0] == "in",
        hasTail: true,
        backgroundColor: background,
        textColor: text,
        isDark: colors[0] == "d"
    )
    return WalletSendCommentBackgroundView.makeImage(parameters: parameters)
}

final class WalletTransactionLongCommentLoom {
    private static let lineLimit = 3
    private static let toggleSpacing: CGFloat = 12
    private static let collapsedID = "longComment.collapsed"
    private static let toggleID = "longComment.toggle"
    private static let expandedID = "longComment.expanded"

    private struct Style: Equatable {
        let textColor = theme.colors.text
        let toggleColor = walletClassicAccent
        let textFont = NSFont.normal(.text)
        let toggleFont = NSFont.medium(.text)
        let scale = System.backingScale
    }

    private struct Content: Equatable {
        let text: String
        let textWidth: CGFloat
        let title: String
        let incoming: Bool
    }

    private struct Text {
        let source: NSAttributedString
        let hosted: LoomHostTextLayout
        let lastLineEdge: CGFloat

        var size: CGSize { hosted.size }

        init?(_ source: NSAttributedString, shape: TextSystem.AttributedParagraphShape) {
            let origins = shape.lines.map { line in
                let pen = CTLineGetPenOffsetForFlush(line.line, line.flush, shape.size.width)
                return CGPoint(x: line.frame.minX + pen, y: line.frame.minY)
            }
            guard let hosted = LoomHostTextLayout(lines: shape.lines.map(\.line), origins: origins, size: shape.size,
                                                  lineHeight: shape.lineHeight, string: source, paletteIdentity: 0, supported: true) else { return nil }
            self.source = source
            self.hosted = hosted
            lastLineEdge = shape.lines.last?.frame.maxX ?? 0
        }
    }

    private struct Layout {
        let body: Text
        let toggle: Text?
        let bodySpans: Value
        let toggleSpans: Value

        var textWidth: CGFloat {
            guard let toggle else { return body.size.width }
            return max(body.size.width, body.lastLineEdge + Self.toggleWidth(toggle))
        }
        var size: CGSize { CGSize(width: textWidth + 34, height: max(34, body.size.height + 14)) }

        static func toggleWidth(_ toggle: Text) -> CGFloat {
            toggle.size.width + WalletTransactionLongCommentLoom.toggleSpacing
        }

        func record(incoming: Bool, scale: CGFloat) -> Value {
            let size = self.size
            let x: CGFloat = incoming ? 20 : 14
            let y = floorToScreenPixels(scale, (size.height - body.size.height) / 2)
            var fields: [String: Value] = [
                "width": .double(size.width),
                "height": .double(size.height),
                "bodySpans": bodySpans,
                "bodyX": .double(x),
                "bodyY": .double(y),
                "bodyWidth": .double(body.size.width),
                "bodyHeight": .double(body.size.height),
            ]
            if let toggle {
                fields["toggleSpans"] = toggleSpans
                fields["toggleX"] = .double(x + body.lastLineEdge + WalletTransactionLongCommentLoom.toggleSpacing)
                fields["toggleY"] = .double(y + body.size.height - toggle.size.height)
                fields["toggleWidth"] = .double(toggle.size.width)
                fields["toggleHeight"] = .double(toggle.size.height)
            }
            return .record(fields)
        }
    }

    private let registry: LoomHostText
    private var content: Content?
    private var layouts: (collapsed: Layout, expanded: Layout)?
    private var style: Style?

    init(registry: LoomHostText) {
        self.registry = registry
    }

    func record(text: String, modalWidth: CGFloat, incoming: Bool) -> Value {
        let value = Content(text: text, textWidth: min(280, modalWidth - 120), title: L.wallet.transactionControllerShowMore, incoming: incoming)
        let style = Style()
        if value != content || style != self.style {
            content = value
            makeLayouts(value, style: style)
        }
        guard let layouts else { return .null }
        return .record([
            "bubble": .string(walletTransactionBubbleName(incoming: incoming)),
            "smooth": .bool(style.scale == 1),
            "collapsed": layouts.collapsed.record(incoming: incoming, scale: style.scale),
            "expanded": layouts.expanded.record(incoming: incoming, scale: style.scale),
        ])
    }

    private func discardLayouts() {
        layouts = nil
        registry.unregister(Self.collapsedID)
        registry.unregister(Self.toggleID)
        registry.unregister(Self.expandedID)
    }

    private func makeLayouts(_ content: Content, style: Style) {
        self.style = style
        let text = NSAttributedString(string: content.text, attributes: [.font: style.textFont, .foregroundColor: style.textColor])
        let full = TextSystem.shapeAttributedParagraph(text, width: content.textWidth)
        guard full.lines.count > Self.lineLimit, let expanded = Text(text, shape: full) else {
            discardLayouts()
            return
        }
        let title = NSAttributedString(string: content.title, attributes: [.font: style.toggleFont, .foregroundColor: style.toggleColor])
        let titleShape = TextSystem.shapeAttributedParagraph(title, width: content.textWidth, lineLimit: 1)
        guard let toggle = Text(title, shape: titleShape) else {
            discardLayouts()
            return
        }
        let reservedWidth = Layout.toggleWidth(toggle)
        let visibleWidth = full.lines.prefix(Self.lineLimit).map(\.frame.maxX).max() ?? content.textWidth
        let collapsedWidth = min(content.textWidth, max(visibleWidth, reservedWidth + 40))
        let collapsedShape = TextSystem.shapeAttributedParagraph(text, width: collapsedWidth, lineLimit: Self.lineLimit, truncationReserve: reservedWidth)
        guard let collapsed = Text(text, shape: collapsedShape) else {
            discardLayouts()
            return
        }
        layouts = (
            Layout(body: collapsed, toggle: toggle, bodySpans: registry.registerWalletSpans(collapsed.hosted, id: Self.collapsedID), toggleSpans: registry.registerWalletSpans(toggle.hosted, id: Self.toggleID)),
            Layout(body: expanded, toggle: nil, bodySpans: registry.registerWalletSpans(expanded.hosted, id: Self.expandedID), toggleSpans: .null)
        )
    }
}
