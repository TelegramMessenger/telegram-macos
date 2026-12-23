import Foundation
import ChatCore
import ChatDrawnRows
import LoomUI
import ChatHistoryModel
import ChatModeTypes
import FoundationUtils
import InputTextView
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import Colors

extension ChatCompactChrome {
    public struct MarkupSource {
        public struct Button {
            public let button: ReplyMarkupButton
            public let title: ChatCardText
            public let fill: PlatformColor?
            public let blur: PlatformColor?
            public let icon: CGImage?
        }

        public let rows: [[Button]]

        public var height: CGFloat {
            CGFloat(rows.count) * ReplyMarkupNode.buttonHeight + CGFloat(rows.count - 1) * ReplyMarkupNode.buttonPadding
        }
    }

    public struct Markup {
        public struct Button {
            public let source: MarkupSource.Button
            public let text: ChatDrawnSelectableText
            public let width: CGFloat
        }

        public let source: MarkupSource
        public let rows: [[Button]]
        public let width: CGFloat
    }

    public static let markupInset: CGFloat = 4

    public static func markupSupported(_ message: Message) -> Bool {
        guard let attribute = message.replyMarkup else { return true }
        let suggest = [SuggestedPostMessageAttribute.commandApprove, SuggestedPostMessageAttribute.commandDecline, SuggestedPostMessageAttribute.commandChanges]
        return attribute.rows.allSatisfy { row in
            !row.buttons.isEmpty && row.buttons.allSatisfy { button in
                if case let .url(url) = button.action, suggest.contains(url) { return false }
                return true
            }
        }
    }

    public static func markupSource(_ message: Message, entry: ChatHistoryEntry, presentation: TelegramPresentationTheme,
                             isIncoming: Bool) -> (supported: Bool, source: MarkupSource?) {
        guard let attribute = message.replyMarkup else { return (true, nil) }
        guard attribute.flags.contains(.inline), entry.additionalData.canHighlightLinks || !isIncoming, !message.hasExtendedMedia else {
            return (true, nil)
        }
        guard !attribute.rows.isEmpty else { return (true, nil) }
        guard markupSupported(message) else { return (false, nil) }
        let invoice = message.anyMedia as? TelegramMediaInvoice
        let paid = invoice?.receiptMessageId != nil
        let xtr = invoice?.currency == XTR
        let rows = attribute.rows.map { row in
            row.buttons.map { button in
                var styleColor: PlatformColor?
                switch button.style?.color {
                case .success?: styleColor = presentation.colors.greenUI.withAlphaComponent(0.8)
                case .danger?: styleColor = presentation.colors.redUI.withAlphaComponent(0.8)
                case .primary?: styleColor = presentation.colors.accent.withAlphaComponent(0.8)
                case nil: styleColor = nil
                }
                let textColor: PlatformColor
                if let styleColor {
                    textColor = styleColor.sRGB.lightness > 0.8 ? PlatformColor(0x000000) : PlatformColor(0xffffff)
                } else {
                    textColor = presentation.controllerBackgroundMode.hasWallpaper ? presentation.chatServiceItemTextColor : presentation.colors.text
                }
                let (fill, blur): (PlatformColor?, PlatformColor?)
                if let styleColor {
                    (fill, blur) = (styleColor, nil)
                } else if !TelegramUtilsHooks.shared.isLite(.blur) && presentation.shouldBlurService {
                    (fill, blur) = (nil, presentation.blurServiceColor)
                } else {
                    (fill, blur) = (presentation.hasWallpaper ? presentation.chatServiceItemColor : presentation.colors.grayForeground, nil)
                }
                let title = markupTitle(paid ? L.message.replyActionButtonShowReceipt : button.title.fixed, iconFileId: button.style?.iconFileId, color: textColor)
                return MarkupSource.Button(button: button, title: title, fill: fill, blur: blur,
                                           icon: markupIcon(button.action, presentation: presentation, xtr: xtr))
            }
        }
        return (true, MarkupSource(rows: rows))
    }

    public static func markupTitle(_ string: String, iconFileId: Int64?, color: PlatformColor) -> ChatCardText {
        let isBlank = string.unicodeScalars.allSatisfy { $0.properties.isWhitespace || $0.properties.isDefaultIgnorableCodePoint }
        guard let iconFileId else { return .spans(ChatTextSpans(isBlank ? "\u{2800}" : string, color: color, font: .semibold(.short))) }
        return .spans(ChatTextSpans.customEmoji(iconFileId, color: color, font: .semibold(.short))
            .appending(ChatTextSpans(TINY_SPACE + string, color: color, font: .semibold(.short))))
    }

    private static func markupIcon(_ action: ReplyMarkupButtonAction, presentation: TelegramPresentationTheme, xtr: Bool) -> CGImage? {
        switch action {
        case let .url(url):
            return !url.isSingleEmoji ? presentation.chat.serviceIcon(.actionUrl, theme: presentation) : nil
        case .payment:
            return xtr ? nil : presentation.chat.serviceIcon(.invoice, theme: presentation)
        case .switchInline:
            return presentation.chat.serviceIcon(.actionShare, theme: presentation)
        case .openUserProfile:
            return presentation.chat.serviceIcon(.actionProfile, theme: presentation)
        case .openWebApp, .openWebView:
            return presentation.chat.serviceIcon(.actionWebUrl, theme: presentation)
        case .copyText:
            return presentation.chat.serviceIcon(.actionCopy, theme: presentation)
        default:
            return nil
        }
    }

    static func singleLine(_ title: ChatCardText, maxWidth: CGFloat) -> ChatDrawnSelectableText? {
        switch title {
        case let .spans(source) where !source.emojis.isEmpty, let .emoji(source):
            let layout = source.paragraph.layout(width: maxWidth, lineLimit: 1, alignment: .center).selectable(alwaysStaticItems: true)
            return layout.lineCount == 1 ? layout : nil
        case let .spans(source):
            if let label = ChatHostSelectableText(source, width: maxWidth, alignment: .center), label.host.lines.count == 1 { return label }
            var prefix = source.string[...]
            while !prefix.isEmpty {
                prefix.removeLast()
                let truncated = ChatTextSpans(String(prefix) + "…", color: source.color, font: source.font)
                if let label = ChatHostSelectableText(truncated, width: maxWidth, alignment: .center), label.host.lines.count == 1 { return label }
            }
            return nil
        }
    }

    public static func markup(_ source: MarkupSource, width: CGFloat, scale: CGFloat) -> Markup? {
        guard width.isFinite, width > 0 else { return nil }
        var rows: [[Markup.Button]] = []
        for row in source.rows {
            let count = CGFloat(row.count)
            let single = floorToScreenPixels(scale, (width - ReplyMarkupNode.buttonPadding * (count - 1)) / count)
            var buttons: [Markup.Button] = []
            for button in row {
                guard single - 8 > 0 else { return nil }
                guard let text = singleLine(button.title, maxWidth: single - 8) else { return nil }
                buttons.append(Markup.Button(source: button, text: text, width: single))
            }
            rows.append(buttons)
        }
        return Markup(source: source, rows: rows, width: width)
    }

    public static func addMarkup(_ markup: Markup, isIncoming: Bool, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        addMarkup(markup, frame: chrome.frame, isIncoming: isIncoming, families: &chrome.families, extras: &chrome.extras)
    }

    public static func addMarkup(_ markup: Markup, frame: CGRect, isIncoming: Bool, families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras) -> Bool {
        let origin = CGPoint(x: frame.minX + (isIncoming ? ChatCompactRowGeometry.additionInset : 0), y: frame.maxY + markupInset)
        return addMarkup(markup, origin: origin, outer: 12, families: &families, extras: &extras)
    }

    public static func addMarkup(_ markup: Markup, origin: CGPoint, outer: CGFloat, families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras, pressable: Bool = false) -> Bool {
        let lastRow = markup.rows.count - 1
        let small: CGFloat = .cornerRadius
        var y: CGFloat = 0
        for (rowIndex, row) in markup.rows.enumerated() {
            var x: CGFloat = 0
            let lastColumn = row.count - 1
            for (column, button) in row.enumerated() {
                let w = column == lastColumn ? markup.width - x : button.width
                let rect = CGRect(x: origin.x + x, y: origin.y + y, width: w, height: ReplyMarkupNode.buttonHeight)
                guard ChatLoomDrawnChrome.valid(rect) else { return false }
                var element = ChatLoomDrawnElement.rect("mk\(rowIndex)_\(column)", rect, color: .clear, radius: small)
                if let fill = button.source.fill {
                    element.color = fill
                } else if let blur = button.source.blur {
                    element.material = blur
                }
                let bottomLeading = rowIndex == lastRow && column == 0 ? outer : small
                let bottomTrailing = rowIndex == lastRow && column == lastColumn ? outer : small
                if bottomLeading != small || bottomTrailing != small {
                    element.corners = .init(small, small, bottomLeading, bottomTrailing)
                    element.continuous = false
                }
                let textSize = button.text.layoutSize
                let textOrigin = CGPoint(x: rect.minX + round((rect.width - textSize.width) / 2), y: rect.minY + round((rect.height - textSize.height) / 2))
                guard let used = ChatLoomTextBubble.textFamilies(button.text), ChatLoomDrawnChrome.valid(CGRect(origin: textOrigin, size: textSize)) else { return false }
                families.formUnion(used)
                let suffix = "mk\(rowIndex)_\(column)"
                let text = ChatLoomTextBubble.Text(button.text, drawingSize: textSize, origin: textOrigin)
                if pressable {
                    element.custom = "markupButton"
                    element.extra = [
                        "textIndex": .int(extras.parts.count),
                        "tx": .double(textOrigin.x - rect.minX), "ty": .double(textOrigin.y - rect.minY)
                    ]
                    if let icon = button.source.icon {
                        element.extra["icon"] = .string(ChatLoomDrawnGeneratedImages.name(icon))
                        element.extra["iw"] = .double(icon.backingSize.width)
                        element.extra["ih"] = .double(icon.backingSize.height)
                    }
                }
                guard element.valid else { return false }
                extras.rich.append(element)
                extras.parts.append(.init(suffix: pressable ? "~" + suffix : suffix, text: text))
                if !pressable, let icon = button.source.icon {
                    let size = icon.backingSize
                    var iconElement = ChatLoomDrawnGeneratedImages.element(suffix + ".icon", icon,
                                                                           CGRect(x: rect.maxX - size.width - 5, y: rect.minY + 5, width: size.width, height: size.height))
                    iconElement.overlay = true
                    guard iconElement.valid else { return false }
                    extras.rich.append(iconElement)
                }
                extras.anchors.append(("markup:\(rowIndex):\(column)", rect))
                x += w + ReplyMarkupNode.buttonPadding
            }
            y += ReplyMarkupNode.rowHeight
        }
        families.insert(.markup)
        return true
    }

    public static func activateMarkup(_ anchor: String, markup: Markup?, message: Message?, interaction: ChatInteraction) -> Bool? {
        let parts = anchor.split(separator: ":")
        guard parts.count == 3, parts[0] == "markup" else { return nil }
        guard interaction.mode != .preview, let markup, let message, let row = Int(parts[1]), let column = Int(parts[2]), markup.rows.indices.contains(row),
              markup.rows[row].indices.contains(column) else { return false }
        interaction.processBotKeyboard(with: message).proccess(markup.rows[row][column].source.button, { _ in })
        return true
    }
}
