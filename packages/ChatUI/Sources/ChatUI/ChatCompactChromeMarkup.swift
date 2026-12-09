import Cocoa
import CoreText
import LoomCore
import LoomUI
import ChatHistoryModel
import ChatModeTypes
import FoundationUtils
import InlineStickerLayer
import InputTextView
import Localization
import MessageUtils
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

extension ChatCompactChrome {
    struct MarkupSource {
        struct Button {
            let button: ReplyMarkupButton
            let title: NSAttributedString
            let fill: NSColor?
            let blur: NSColor?
            let icon: CGImage?
        }

        let rows: [[Button]]

        var height: CGFloat {
            CGFloat(rows.count) * ReplyMarkupNode.buttonHeight + CGFloat(rows.count - 1) * ReplyMarkupNode.buttonPadding
        }
    }

    struct Markup {
        struct Button {
            let source: MarkupSource.Button
            let text: ChatDrawnSelectableText
            let width: CGFloat
        }

        let source: MarkupSource
        let rows: [[Button]]
        let width: CGFloat
    }

    static let markupInset: CGFloat = 4

    static func markupSupported(_ message: Message) -> Bool {
        guard let attribute = message.replyMarkup else { return true }
        let suggest = [SuggestedPostMessageAttribute.commandApprove, SuggestedPostMessageAttribute.commandDecline, SuggestedPostMessageAttribute.commandChanges]
        return attribute.rows.allSatisfy { row in
            !row.buttons.isEmpty && row.buttons.allSatisfy { button in
                if case let .url(url) = button.action, suggest.contains(url) { return false }
                return true
            }
        }
    }

    static func markupSource(_ message: Message, entry: ChatHistoryEntry, presentation: TelegramPresentationTheme,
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
        let numbered = entry.additionalData.fastButtons
        var number = 0
        var rows: [[MarkupSource.Button]] = []
        for row in attribute.rows {
            var buttons: [MarkupSource.Button] = []
            for button in row.buttons {
                number += 1
                var styleColor: NSColor?
                switch button.style?.color {
                case .success?: styleColor = presentation.colors.greenUI.withAlphaComponent(0.8)
                case .danger?: styleColor = presentation.colors.redUI.withAlphaComponent(0.8)
                case .primary?: styleColor = presentation.colors.accent.withAlphaComponent(0.8)
                case nil: styleColor = nil
                }
                let textColor: NSColor
                if let styleColor {
                    textColor = styleColor.lightness > 0.8 ? NSColor(0x000000) : NSColor(0xffffff)
                } else {
                    textColor = presentation.controllerBackgroundMode.hasWallpaper ? presentation.chatServiceItemTextColor : presentation.colors.text
                }
                let fill: NSColor?
                let blur: NSColor?
                if let styleColor {
                    fill = styleColor
                    blur = nil
                } else if !TelegramUtilsHooks.shared.isLite(.blur) && presentation.shouldBlurService {
                    fill = nil
                    blur = presentation.blurServiceColor
                } else if presentation.hasWallpaper {
                    fill = presentation.chatServiceItemColor
                    blur = nil
                } else {
                    fill = presentation.colors.grayForeground
                    blur = nil
                }
                let plainTitle = markupTitle(paid ? L.message.replyActionButtonShowReceipt : button.title.fixed, iconFileId: button.style?.iconFileId, color: textColor)
                let title = numbered && number <= fastButtonsLimit ? fastButtonTitle(plainTitle, number: number, color: textColor) : plainTitle
                buttons.append(MarkupSource.Button(button: button, title: title, fill: fill, blur: blur,
                                                   icon: markupIcon(button.action, presentation: presentation, xtr: xtr)))
            }
            rows.append(buttons)
        }
        return (true, MarkupSource(rows: rows))
    }

    static let fastButtonsLimit = 9

    static func fastButtonTitle(_ title: NSAttributedString, number: Int, color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: .initialize(string: "\(number)  ", color: color.withAlphaComponent(0.6), font: .semibold(.short)))
        result.append(title)
        return result
    }

    static func markupTitle(_ string: String, iconFileId: Int64?, color: NSColor) -> NSAttributedString {
        let title = NSMutableAttributedString(attributedString: .initialize(string: string, color: color, font: .semibold(.short)))
        guard let iconFileId else { return title }
        title.insert(.initialize(string: clown_space, color: color, font: .semibold(.short)), at: 0)
        let icon = InlineStickerItem(source: .attribute(.init(fileId: iconFileId, file: nil, emoji: clown, color: nil)))
        title.addAttribute(TextInputAttributes.embedded, value: icon, range: NSRange(location: 0, length: clown.length))
        return title
    }

    private static func embedsEmoji(_ title: NSAttributedString) -> Bool {
        var found = false
        title.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: title.length)) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    private static func emojiLine(_ title: NSAttributedString, maxWidth: CGFloat) -> TextViewLayout? {
        let layout = TextViewLayout(title, maximumNumberOfLines: 1, truncationType: .end, alignment: .center, alwaysStaticItems: true)
        layout.measure(width: maxWidth)
        guard layout.lines.count == 1 else { return nil }
        return layout
    }

    private static func markupIcon(_ action: ReplyMarkupButtonAction, presentation: TelegramPresentationTheme, xtr: Bool) -> CGImage? {
        switch action {
        case let .url(url):
            return !url.isSingleEmoji ? presentation.chat.chatActionUrl(theme: presentation) : nil
        case .payment:
            return xtr ? nil : presentation.chat.chatInvoiceAction(theme: presentation)
        case .switchInline:
            return presentation.chat.chatActionShare(theme: presentation)
        case .openUserProfile:
            return presentation.chat.chatActionProfile(theme: presentation)
        case .openWebApp, .openWebView:
            return presentation.chat.chatActionWebUrl(theme: presentation)
        case .copyText:
            return presentation.chat.chatActionCopy(theme: presentation)
        default:
            return nil
        }
    }

    private static func singleLine(_ title: NSAttributedString, maxWidth: CGFloat) -> (NSAttributedString, LoomHostTextLayout)? {
        if let base = ChatCompactTextLayout.body(title, maxWidth: maxWidth), base.lines.count == 1 { return (title, base) }
        let string = title.string as NSString
        var length = string.length
        while length > 0 {
            length = string.rangeOfComposedCharacterSequence(at: length - 1).location
            let truncated = NSMutableAttributedString(attributedString: title.attributedSubstring(from: NSRange(location: 0, length: length)))
            truncated.append(NSAttributedString(string: "\u{2026}", attributes: title.attributes(at: max(0, length - 1), effectiveRange: nil)))
            if let base = ChatCompactTextLayout.body(truncated, maxWidth: maxWidth), base.lines.count == 1 { return (truncated, base) }
        }
        return nil
    }

    static func markup(_ source: MarkupSource, width: CGFloat, scale: CGFloat) -> Markup? {
        guard width.isFinite, width > 0 else { return nil }
        var rows: [[Markup.Button]] = []
        for row in source.rows {
            let count = CGFloat(row.count)
            let single = floorToScreenPixels(scale, (width - ReplyMarkupNode.buttonPadding * (count - 1)) / count)
            var buttons: [Markup.Button] = []
            for button in row {
                guard single - 8 > 0 else { return nil }
                if embedsEmoji(button.title) {
                    guard let text = emojiLine(button.title, maxWidth: single - 8) else { return nil }
                    buttons.append(Markup.Button(source: button, text: text, width: single))
                    continue
                }
                guard let line = singleLine(button.title, maxWidth: single - 8) else { return nil }
                let (title, base) = line
                let origins = zip(base.lines, base.origins).map { line, origin in
                    CGPoint(x: CGFloat(CTLineGetPenOffsetForFlush(line, 0.5, Double(base.size.width))), y: origin.y)
                }
                guard let host = LoomHostTextLayout(lines: base.lines, origins: origins, size: base.size, lineHeight: base.lineHeight, string: title,
                                                    paletteIdentity: 0, supported: true) else { return nil }
                let text = ChatHostSelectableText(host: host, string: title, interactions: TextViewInteractions(), mayItems: false)
                buttons.append(Markup.Button(source: button, text: text, width: single))
            }
            rows.append(buttons)
        }
        return Markup(source: source, rows: rows, width: width)
    }

    static func addMarkup(_ markup: Markup, isIncoming: Bool, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        addMarkup(markup, frame: chrome.frame, isIncoming: isIncoming, families: &chrome.families, extras: &chrome.extras)
    }

    static func addMarkup(_ markup: Markup, frame: CGRect, isIncoming: Bool, families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras) -> Bool {
        let origin = CGPoint(x: frame.minX + (isIncoming ? ChatCompactRowGeometry.additionInset : 0), y: frame.maxY + markupInset)
        return addMarkup(markup, origin: origin, outer: 12, families: &families, extras: &extras)
    }

    static func addMarkup(_ markup: Markup, origin: CGPoint, outer: CGFloat, families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras, pressable: Bool = false) -> Bool {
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
                    element.clip = true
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

    static func activateMarkup(_ anchor: String, markup: Markup?, message: Message?, interaction: ChatInteraction) -> Bool? {
        let parts = anchor.split(separator: ":")
        guard parts.count == 3, parts[0] == "markup" else { return nil }
        guard interaction.mode != .preview, let markup, let message, let row = Int(parts[1]), let column = Int(parts[2]), markup.rows.indices.contains(row),
              markup.rows[row].indices.contains(column) else { return false }
        interaction.processBotKeyboard(with: message).proccess(markup.rows[row][column].source.button, { _ in })
        return true
    }
}
