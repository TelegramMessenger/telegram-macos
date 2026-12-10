import Cocoa
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import Postbox
import TelegramTheme
import TGUIKit

final class ChatCompactAssistantWidgetItem: HostedRowItem {
    static let inset = ChatCompactRowGeometry.leftInset
    static let verticalInset: CGFloat = 3

    let entry: ChatHistoryEntry
    let message: Message
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let content: ChatAssistantWidgetAttribute.Content

    private(set) var cardSize: CGSize = .zero
    private(set) var caption: TextViewLayout?
    private(set) var badge: TextViewLayout?
    private(set) var texts: [(layout: TextViewLayout, origin: CGPoint)] = []
    private(set) var buttons: [(title: TextViewLayout, frame: CGRect, enabled: Bool, invoke: () -> Void)] = []
    private var measuredWidth: CGFloat = 0
    private var clockLayout: (second: Int32, layout: TextViewLayout)?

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

    private init(_ size: NSSize, entry: ChatHistoryEntry, message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, content: ChatAssistantWidgetAttribute.Content) {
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

    override var backdorColor: NSColor { .clear }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard width.isFinite, width > 0, width != measuredWidth else { return result }
        measuredWidth = width
        let available = max(40, min(width - 2 * Self.inset, 600))
        if !message.text.isEmpty {
            caption = text(message.text, color: presentation.colors.text, font: .normal(.text), width: available)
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

    private func text(_ value: String, color: NSColor, font: NSFont, width: CGFloat, lines: Int32 = 0) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: value, color: color, font: font), maximumNumberOfLines: lines, truncationType: .end)
        layout.measure(width: max(1, width))
        return layout
    }

    func clockText(_ clock: ChatAssistantCard.Clock) -> TextViewLayout {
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
        let layout = text(value, color: presentation.colors.grayText, font: .normal(.short), width: 64, lines: 1)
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
        badge = text(card.badge, color: colors.background, font: .medium(11), width: 20, lines: 1)

        func add(_ value: String, x: CGFloat, width: CGFloat, color: NSColor, font: NSFont, gap: CGFloat, lines: Int32 = 0) {
            guard !value.isEmpty else { return }
            let layout = text(value, color: color, font: font, width: width, lines: lines)
            texts.append((layout, CGPoint(x: x, y: y)))
            y += ceil(layout.layoutSize.height) + gap
        }

        let titleWidth = headlineWidth - (card.clock == nil ? 0 : 65)
        add(card.title, x: headlineInset, width: titleWidth, color: colors.text, font: .medium(.text), gap: 2, lines: 2)
        add(card.subtitle, x: headlineInset, width: headlineWidth, color: colors.grayText, font: .normal(.short), gap: 0, lines: 1)
        y = max(y, padding + 18)
        if !card.body.isEmpty {
            y += 7
            add(card.body, x: padding, width: bodyWidth, color: colors.text, font: .normal(.short), gap: 0)
        }
        for (index, step) in card.steps.enumerated() {
            y += 5
            let number = text("\(index + 1).", color: colors.accent, font: .medium(.short), width: 22, lines: 1)
            texts.append((number, CGPoint(x: padding, y: y)))
            add(step, x: headlineInset, width: headlineWidth, color: colors.text, font: .normal(.short), gap: 0)
        }

        let contents = chatInteraction.mode.customChatContents
        let actions: [(String, Bool, () -> Void)]
        if card.kind == .status || card.kind == .loop || card.kind == .plan {
            actions = contents?.sideAction(message)?.buttons.map { ($0.label, $0.state == .ready, $0.invoke) } ?? []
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
                add(card.footer, x: padding, width: bodyWidth, color: colors.grayText, font: .normal(.short), gap: 0, lines: 1)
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
                    let layout = text(title, color: enabled ? colors.accent : colors.grayText, font: .medium(.short), width: (wraps ? bodyWidth : maxWidth) - 14, lines: 1)
                    let frame = CGRect(x: x, y: y, width: ceil(layout.layoutSize.width) + 14, height: 24)
                    buttons.append((layout, frame, enabled, invoke))
                    x = frame.maxX + gap
                }
                y += 24
            }
        }
        cardSize = CGSize(width: width, height: y + padding)
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let object = object as? ChatCompactAssistantWidgetItem else { return false }
        return entry == object.entry
    }
}

extension ChatLoomDrawnCard {
    static func assistantWidget(_ item: ChatCompactAssistantWidgetItem, width: CGFloat, height: CGFloat, env: Env) -> Self? {
        guard item.cardSize.width > 0, item.cardSize.height > 0 else { return nil }
        let colors = item.presentation.colors
        var card = Self(kind: .assistantWidget, families: .activityRows)
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        if let caption = item.caption {
            card.add(.text(caption, CGPoint(x: ChatCompactAssistantWidgetItem.inset, y: ChatCompactAssistantWidgetItem.verticalInset)))
            card.role(caption, .body, selectable: true)
        }
        let frame = CGRect(origin: CGPoint(x: ChatCompactAssistantWidgetItem.inset, y: item.cardTop), size: item.cardSize)
        let bounds = CGRect(origin: .zero, size: item.cardSize)
        card.open("widget", frame: frame, radius: 10, clips: true)
        switch item.content {
        case let .html(image, _):
            card.add(.picture(image, bounds, flipped: false))
        case let .card(model):
            if model.clock?.isRunning == true, let state = env.state {
                let list = state.list
                let key = env.key
                state.observe(key, "assistantWidget.clock", signal: {
                    ChatLoomDrawnActivityClock.ticks(while: { [weak list] in
                        (list?.item(for: key) as? ChatCompactAssistantWidgetItem)?.hasRunningClock == true
                    })
                })
            }
            card.add(.fill(bounds, colors.grayBackground, radius: 10))
            if let badge = item.badge {
                let dot = CGRect(x: 10, y: 10, width: 18, height: 18)
                card.add(.fill(dot, colors.text, radius: 9))
                card.add(.text(badge, ActivityGeometry.centered(badge.layoutSize, in: dot)))
            }
            if let clock = model.clock {
                let layout = item.clockText(clock)
                card.add(.text(layout, CGPoint(x: bounds.width - layout.layoutSize.width - 10, y: 10)))
            }
            for (text, origin) in item.texts {
                card.add(.text(text, origin))
                card.role(text, .body, selectable: true)
            }
            for (index, button) in item.buttons.enumerated() {
                card.add(.fill(button.frame, colors.grayForeground, radius: 7))
                card.add(.text(button.title, ActivityGeometry.centered(button.title.layoutSize, in: button.frame)))
                if button.enabled {
                    let region = "button.\(index)"
                    card.add(.hover(button.frame, color: colors.accent.withAlphaComponent(0.10), radius: 7, tooltip: nil))
                    card.add(.tap(button.frame, region))
                    card.region(region, button.frame)
                }
            }
        }
        return card
    }

    static func performAssistantWidget(_ region: String, item: ChatCompactAssistantWidgetItem) -> Bool {
        guard region.hasPrefix("button."), let index = Int(region.dropFirst(7)),
              item.buttons.indices.contains(index), item.buttons[index].enabled else { return false }
        item.buttons[index].invoke()
        return true
    }
}
