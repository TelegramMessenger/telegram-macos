import Foundation
import Colors
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import TelegramCore
import TelegramTheme

final class ChatCompactAssistantWidgetItem: HostedRowItem {
    static var inset: CGFloat { ChatCompactRowGeometry.leftInset }
    static let verticalInset: CGFloat = 3

    let entry: ChatHistoryEntry
    let message: EngineRawMessage
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let content: ChatAssistantWidgetAttribute.Content

    private(set) var cardSize: CGSize = .zero
    private(set) var caption: ChatHostSelectableText?
    private(set) var badge: ChatHostSelectableText?
    private(set) var texts: [(layout: ChatHostSelectableText, origin: CGPoint)] = []
    private(set) var buttons: [(title: ChatHostSelectableText, frame: CGRect, enabled: Bool, invoke: () -> Void)] = []
    private(set) var photoPreview: (image: TelegramMediaImage, frame: CGRect)?
    private var measuredWidth: CGFloat = 0
    private var clockLayout: (second: Int32, layout: ChatHostSelectableText?)?

    var hasRunningClock: Bool {
        guard case let .card(card) = content else { return false }
        return card.clock?.isRunning == true
    }

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactAssistantWidgetItem? {
        guard let message = entry.message, interaction.mode.customChatContents?.kind.isAIAssistant == true,
              let attribute = message.attributes.first(where: { $0 is ChatAssistantWidgetAttribute }) as? ChatAssistantWidgetAttribute,
              let content = attribute.content else { return nil }
        return ChatCompactAssistantWidgetItem(size, entry: entry, message: message, interaction: interaction, presentation: presentation, content: content)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, message: EngineRawMessage, interaction: ChatInteraction, presentation: TelegramPresentationTheme, content: ChatAssistantWidgetAttribute.Content) {
        self.entry = entry
        self.message = message
        self.chatInteraction = interaction
        self.presentation = presentation
        self.content = content
        super.init(size, stableId: entry.stableId)
    }

    var cardTop: CGFloat {
        Self.verticalInset + (caption.map { ceil($0.layoutSize.height) + 6 } ?? 0)
    }

    override var height: CGFloat {
        cardTop + cardSize.height + Self.verticalInset
    }

    override var backdorColor: PlatformColor { .clear }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard width.isFinite, width > 0, width != measuredWidth else { return result }
        measuredWidth = width
        let available = max(40, min(width - 2 * Self.inset, 600))
        if !message.text.isEmpty {
            caption = text(message.text, color: presentation.colors.text, size: .text, width: available)
        }

        switch content {
        case let .html(_, size):
            let scale = min(1, available / size.width)
            cardSize = CGSize(width: floor(size.width * scale), height: ceil(size.height * scale))
        case let .card(card):
            measure(card, width: available)
        }
        return result
    }

    private func text(_ value: String, color: PlatformColor, size: CGFloat, medium: Bool = false, width: CGFloat, lines: Int = 0) -> ChatHostSelectableText? {
        ChatHostSelectableText(ChatTextSpans(value, color: color, font: medium ? .medium(size) : .normal(size)), width: max(1, width), lines: lines, mode: .textView, mayItems: true)
    }

    func clockText(_ clock: ChatAssistantCard.Clock) -> ChatHostSelectableText? {
        let now = Int32(Date().timeIntervalSince1970)
        if let clockLayout, clockLayout.second == now { return clockLayout.layout }
        let seconds: Int64
        switch clock {
        case let .countdown(end): seconds = max(0, Int64(end) - Int64(now))
        case let .elapsed(start, end): seconds = max(0, Int64(end ?? now) - Int64(start))
        }
        let minutes = seconds / 60
        let value = minutes >= 60
            ? String(format: "%lld:%02lld:%02lld", minutes / 60, minutes % 60, seconds % 60)
            : String(format: "%lld:%02lld", minutes, seconds % 60)
        let layout = text(value, color: presentation.colors.grayText, size: .short, width: 64, lines: 1)
        clockLayout = (now, layout)
        return layout
    }

    private func measure(_ card: ChatAssistantCard, width: CGFloat) {
        let colors = presentation.colors
        let padding: CGFloat = 10
        let bodyWidth = width - padding * 2
        let headlineInset: CGFloat = 34
        let headlineWidth = width - headlineInset - padding
        var y = padding
        texts.removeAll(keepingCapacity: true)
        buttons.removeAll(keepingCapacity: true)
        badge = text(card.badge, color: colors.background, size: 11, medium: true, width: 20, lines: 1)

        func add(_ value: String, x: CGFloat, width: CGFloat, color: PlatformColor, size: CGFloat, medium: Bool = false, gap: CGFloat, lines: Int = 0) {
            guard !value.isEmpty, let layout = text(value, color: color, size: size, medium: medium, width: width, lines: lines) else { return }
            texts.append((layout, CGPoint(x: x, y: y)))
            y += ceil(layout.layoutSize.height) + gap
        }

        let titleWidth = headlineWidth - (card.clock == nil ? 0 : 65)
        add(card.title, x: headlineInset, width: titleWidth, color: colors.text, size: .text, medium: true, gap: 2, lines: 2)
        add(card.subtitle, x: headlineInset, width: headlineWidth, color: colors.grayText, size: .short, gap: 0, lines: 1)
        y = max(y, padding + 18)
        if card.kind == .confirm, let image = message.media.first as? TelegramMediaImage,
           let representation = image.representationForDisplayAtSize(PixelDimensions(400, 200)) {
            let size = representation.dimensions.size.aspectFitted(CGSize(width: bodyWidth, height: 180))
            let frame = CGRect(x: padding, y: y + 7, width: max(1, size.width), height: max(1, size.height))
            photoPreview = (image, frame)
            y = frame.maxY
        } else if card.kind == .confirm, let file = message.media.first as? TelegramMediaFile, let name = file.fileName {
            y += 7
            add(name, x: padding, width: bodyWidth, color: colors.text, size: .short, medium: true, gap: 0, lines: 2)
        }
        if !card.body.isEmpty {
            y += 7
            add(card.body, x: padding, width: bodyWidth, color: colors.text, size: .short, gap: 0)
        }
        for (index, step) in card.steps.enumerated() {
            y += 5
            if let number = text("\(index + 1).", color: colors.accent, size: .short, medium: true, width: 22, lines: 1) {
                texts.append((number, CGPoint(x: padding, y: y)))
            }
            add(step, x: headlineInset, width: headlineWidth, color: colors.text, size: .short, gap: 0)
        }

        let contents = chatInteraction.mode.customChatContents
        let actions: [ChatCustomCardButton]
        if card.kind == .status || card.kind == .loop || card.kind == .plan {
            actions = contents?.cardButtons(message) ?? []
        } else {
            let id = message.id
            actions = card.buttons.map { button in
                (button.title, true, { [weak contents] in
                    _ = contents?.widgetRequest(messageId: id, data: button.request, completion: { _ in })
                })
            }
        }

        if !actions.isEmpty || !card.footer.isEmpty {
            y += 8
            if actions.isEmpty {
                add(card.footer, x: padding, width: bodyWidth, color: colors.grayText, size: .short, gap: 0, lines: 1)
            } else {
                let gap: CGFloat = 6
                let shared = actions.count > 2 ? 2 : actions.count
                let maxWidth = floor((bodyWidth - gap * CGFloat(shared - 1)) / CGFloat(shared))
                var x = padding
                for (index, (title, enabled, invoke)) in actions.enumerated() {
                    let wraps = index >= shared
                    if wraps {
                        x = padding
                        y += 24 + gap
                    }
                    guard let layout = text(title, color: enabled ? colors.accent : colors.grayText, size: .short, medium: true, width: (wraps ? bodyWidth : maxWidth) - 14, lines: 1) else { continue }
                    let frame = CGRect(x: x, y: y, width: ceil(layout.layoutSize.width) + 14, height: 24)
                    buttons.append((layout, frame, enabled, invoke))
                    x = frame.maxX + gap
                }
                y += 24
            }
        }
        cardSize = CGSize(width: width, height: y + padding)
    }
}
