import Foundation
import ChatCore
import LoomApp
import ChatHistoryModel
import ChatModeTypes
import FoundationUtils
import InputTextView
import TelegramCore
import TelegramLinks
import TelegramTheme
import TelegramUtils
import Colors

extension ChatCompactChrome {
    struct MarkupSource {
        struct Button {
            let button: ReplyMarkupButton
            let title: ChatCardText
            let fill: PlatformColor?
            let blur: PlatformColor?
            let icon: LoomPixelImage?
        }

        let rows: [[Button]]

        var height: CGFloat { keyboard(width: 0, scale: 1)?["height"]?.asFiniteDouble ?? 0 }

        func keyboard(width: CGFloat, scale: CGFloat) -> LoomRecord? {
            ChatHistoryStatus.plan("keyboardText", ["width": .double(width), "scale": .double(scale), "rows": .list(rows.map { .int($0.count) }),
                                                    "keyHeight": .double(ChatHistoryMetrics.current.inlineButtonHeight), "keyInset": .double(ChatHistoryMetrics.current.inlineButtonInset)])
        }
    }

    struct Markup {
        struct Button {
            let source: MarkupSource.Button
            let text: ChatDrawnSelectableText
        }

        let source: MarkupSource
        let rows: [[Button]]
        let width: CGFloat
        let scale: CGFloat

        func frames(_ box: CGRect, above: [CGRect?], gap: CGFloat, list: Bool, leading: Bool) -> [Value]? {
            ChatHistoryStatus.plan("keyboard", [
                "box": ChatLoomDrawnRecord.rect(box), "above": .list(above.map { $0.map(ChatLoomDrawnRecord.rect) ?? .null }), "gap": .double(gap),
                "list": .bool(list), "leading": .bool(leading), "width": .double(width), "scale": .double(scale),
                "keyHeight": .double(ChatHistoryMetrics.current.inlineButtonHeight),
                "rows": .list(rows.map { .list($0.map { ["text": ChatHistoryStatus.size($0.text.layoutSize), "icon": ChatHistoryStatus.size($0.source.icon?.backingSize)] }) })
            ])?["rows"]?.asList
        }
    }

    static let markupInset: CGFloat = 4

    static func markupSupported(_ message: EngineMessage) -> Bool {
        guard let attribute = message._asMessage().replyMarkup else { return true }
        let suggest = [SuggestedPostMessageAttribute.commandApprove, SuggestedPostMessageAttribute.commandDecline, SuggestedPostMessageAttribute.commandChanges]
        return attribute.rows.allSatisfy { row in
            !row.buttons.isEmpty && row.buttons.allSatisfy { button in
                if case let .url(url) = button.action, suggest.contains(url) { return false }
                return true
            }
        }
    }

    static func markupSource(_ message: EngineMessage, entry: ChatHistoryEntry, presentation: TelegramPresentationTheme,
                             isIncoming: Bool, isLogInteraction: Bool) -> (supported: Bool, source: MarkupSource?) {
        let plain = message._asMessage(), suggested = isLogInteraction ? nil : SuggestedPostAnswer.markup(plain)
        guard let attribute = suggested ?? plain.replyMarkup, attribute.flags.contains(.inline), !attribute.rows.isEmpty, !plain.hasExtendedMedia,
              suggested != nil || entry.additionalData.canHighlightLinks || !isIncoming else { return (true, nil) }
        guard markupSupported(message) else { return (false, nil) }
        let invoice = plain.anyMedia as? TelegramMediaInvoice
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
                let textColor = styleColor?.readableInk
                    ?? (presentation.controllerBackgroundMode.hasWallpaper ? presentation.chatServiceItemTextColor : presentation.colors.text)
                let (fill, blur): (PlatformColor?, PlatformColor?)
                if let styleColor {
                    (fill, blur) = (styleColor, nil)
                } else if !isLite(.blur) && presentation.shouldBlurService {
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

    static func markupTitle(_ string: String, iconFileId: Int64?, color: PlatformColor) -> ChatCardText {
        let isBlank = string.unicodeScalars.allSatisfy { $0.properties.isWhitespace || $0.properties.isDefaultIgnorableCodePoint }
        guard let iconFileId else { return .spans(ChatTextSpans(isBlank ? "\u{2800}" : string, color: color, font: .semibold(.short))) }
        return .spans(ChatTextSpans.customEmoji(iconFileId, color: color, font: .semibold(.short))
            .appending(ChatTextSpans(TINY_SPACE + string, color: color, font: .semibold(.short))))
    }

    private static func markupIcon(_ action: ReplyMarkupButtonAction, presentation: TelegramPresentationTheme, xtr: Bool) -> LoomPixelImage? {
        let icon: ChatServiceIcon
        switch action {
        case let .url(url) where !url.isSingleEmoji && !url.hasPrefix("_suggest_"): icon = opensMiniApp(url) ? .actionWebUrl : .actionUrl
        case .urlAuth: icon = .actionUrl
        case .payment where !xtr: icon = .invoice
        case .switchInline: icon = .actionShare
        case .openUserProfile: icon = .actionProfile
        case .openWebApp, .openWebView: icon = .actionWebUrl
        case .copyText: icon = .actionCopy
        default: return nil
        }
        return presentation.chat.serviceIcon(icon, theme: presentation)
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

    static func markup(_ source: MarkupSource, width: CGFloat, scale: CGFloat) -> Markup? {
        guard width.isFinite, width > 0, let widths = source.keyboard(width: width, scale: scale)?["widths"]?.asList else { return nil }
        var rows: [[Markup.Button]] = []
        for (row, limit) in zip(source.rows, widths) {
            guard let limit = limit.asFiniteDouble, limit > 0 else { return nil }
            let buttons = row.compactMap { button in singleLine(button.title, maxWidth: limit).map { Markup.Button(source: button, text: $0) } }
            guard buttons.count == row.count else { return nil }
            rows.append(buttons)
        }
        return Markup(source: source, rows: rows, width: width, scale: scale)
    }

    static func addMarkup(_ markup: Markup, bubble: CGRect, above: [CGRect?] = [], leading: Bool, families: inout ChatLoomBubbleFamilies,
                                 extras: inout ChatLoomTextBubble.Extras, pressable: Bool = false) -> Bool {
        addMarkup(markup, frames: markup.frames(bubble, above: above, gap: markupInset, list: false, leading: leading), families: &families, extras: &extras, pressable: pressable)
    }

    static func addMarkup(_ markup: Markup, content: CGRect, above: [CGRect?] = [], extra: CGFloat = 0, families: inout ChatLoomBubbleFamilies,
                                 extras: inout ChatLoomTextBubble.Extras, pressable: Bool = false) -> Bool {
        addMarkup(markup, frames: markup.frames(content, above: above, gap: ChatHistoryMetrics.defaultContentInnerInset + extra, list: true, leading: false),
                  families: &families, extras: &extras, pressable: pressable)
    }

    private static func addMarkup(_ markup: Markup, frames: [Value]?, families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras, pressable: Bool) -> Bool {
        guard let frames, frames.count == markup.rows.count else { return false }
        for (rowIndex, row) in markup.rows.enumerated() {
            for (column, button) in row.enumerated() {
                guard case let .record(plan)? = frames[rowIndex].asList?[column], let rect = ChatHistoryStatus.rect(plan["frame"]), ChatLoomDrawnChrome.valid(rect),
                      let leading = plan["leading"]?.asFiniteDouble, let trailing = plan["trailing"]?.asFiniteDouble,
                      let tx = plan["text"]?.asList?.first?.asFiniteDouble, let ty = plan["text"]?.asList?.last?.asFiniteDouble else { return false }
                let suffix = "mk\(rowIndex)_\(column)"
                var element = ChatLoomDrawnElement.rect(suffix, rect, color: .clear, radius: .cornerRadius)
                if let fill = button.source.fill {
                    element.color = fill
                } else if let blur = button.source.blur {
                    element.material = blur
                }
                if max(leading, trailing) > CGFloat.cornerRadius {
                    element.corners = .init(.cornerRadius, .cornerRadius, leading, trailing)
                    element.continuous = false
                }
                let text = ChatLoomTextBubble.Text(button.text, drawingSize: button.text.layoutSize, origin: CGPoint(x: rect.minX + tx, y: rect.minY + ty))
                guard let used = ChatLoomTextBubble.textFamilies(button.text), ChatLoomDrawnChrome.valid(CGRect(origin: text.origin, size: button.text.layoutSize)) else { return false }
                families.formUnion(used)
                if pressable {
                    element.custom = "markupButton"
                    element.extra = ["textIndex": .int(extras.parts.count), "tx": .double(tx), "ty": .double(ty)]
                    if let icon = button.source.icon {
                        element.extra["icon"] = .string(ChatLoomDrawnGeneratedImages.name(icon))
                        element.extra["iw"] = .double(icon.backingSize.width)
                        element.extra["ih"] = .double(icon.backingSize.height)
                    }
                }
                guard element.valid else { return false }
                extras.rich.append(element)
                extras.parts.append(.init(suffix: pressable ? "~" + suffix : suffix, text: text))
                if !pressable, let icon = button.source.icon, let frame = ChatHistoryStatus.rect(plan["icon"]) {
                    var iconElement = ChatLoomDrawnGeneratedImages.element(suffix + ".icon", icon, frame.offsetBy(dx: rect.minX, dy: rect.minY))
                    iconElement.overlay = true
                    guard iconElement.valid else { return false }
                    extras.rich.append(iconElement)
                }
                extras.anchors.append(("markup:\(rowIndex):\(column)", rect))
            }
        }
        families.insert(.markup)
        return true
    }

    static func activateMarkup(_ anchor: String, markup: Markup?, message: EngineMessage?, interaction: ChatInteraction) -> Bool? {
        let parts = anchor.split(separator: ":")
        guard parts.count == 3, parts[0] == "markup" else { return nil }
        guard interaction.mode != .preview, let markup, let message, let row = Int(parts[1]), let column = Int(parts[2]), markup.rows.indices.contains(row),
              markup.rows[row].indices.contains(column) else { return false }
        interaction.processBotKeyboard(with: message._asMessage()).proccess(markup.rows[row][column].source.button, { _ in })
        return true
    }
}
