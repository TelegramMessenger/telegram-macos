import Cocoa
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import Postbox
import TelegramTheme
import TGUIKit

final class ChatCompactEmbeddedCardItem: HostedRowItem {
    static let verticalInset: CGFloat = 3
    static let maximumWidth: CGFloat = 480

    let entry: ChatHistoryEntry
    let message: Message
    let chatInteraction: ChatInteraction
    let card: ChatEmbeddedCard
    let revision: Int
    private(set) var contentSize: NSSize = .zero
    private var measuredWidth: CGFloat = 0

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction) -> ChatCompactEmbeddedCardItem? {
        guard let message = entry.message, interaction.mode.customChatContents?.kind.isAIAssistant == true,
              let attribute = message.attributes.first(where: { $0 is ChatEmbeddedCardAttribute }) as? ChatEmbeddedCardAttribute,
              let card = attribute.card else { return nil }
        return ChatCompactEmbeddedCardItem(size, entry: entry, message: message, interaction: interaction, card: card)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, message: Message, interaction: ChatInteraction, card: ChatEmbeddedCard) {
        self.entry = entry
        self.message = message
        self.chatInteraction = interaction
        self.card = card
        self.revision = card.revision
        super.init(size, stableId: entry.stableId)
    }

    var contentLeft: CGFloat {
        entry.renderType == .bubble ? ChatCompactRowGeometry.leftInset : ChatCompactRowGeometry.listLeftInset(avatarColumn: ChatCompactChrome.listAvatarColumn(chatInteraction))
    }

    override var height: CGFloat {
        contentSize.height + ChatCompactEmbeddedCardItem.verticalInset * 2
    }

    override var backdorColor: NSColor { .clear }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard width.isFinite, width > 0, measuredWidth != width || contentSize == .zero else { return result }
        measuredWidth = width
        let available = max(200, min(width - contentLeft - ChatCompactRowGeometry.leftInset, ChatCompactEmbeddedCardItem.maximumWidth))
        if Thread.isMainThread {
            contentSize = NSMakeSize(available, card.measure(width: available))
        } else {
            contentSize = NSMakeSize(available, card.estimatedHeight(for: available))
            DispatchQueue.main.async { [weak self] in
                self?.settle(available)
            }
        }
        return result
    }

    private func settle(_ width: CGFloat) {
        guard contentSize.width == width else { return }
        let height = card.measure(width: width)
        guard abs(height - contentSize.height) > 0.5 else { return }
        contentSize = NSMakeSize(width, height)
        if let model = owner as? ChatLoomHistoryModel {
            model.noteStructuralHeight(of: self) {}
        } else {
            noteHeightOfRow(animated: false)
        }
    }

    override func viewClass() -> AnyClass {
        ChatCompactEmbeddedCardView.self
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let object = object as? ChatCompactEmbeddedCardItem else { return false }
        return entry == object.entry && card === object.card && revision == object.revision
    }
}

private final class ChatCompactEmbeddedCardView: HostedRowView {
    private weak var cardView: NSView?

    override var backdorColor: NSColor { .clear }

    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        guard let item = item as? ChatCompactEmbeddedCardItem else { return }
        let view = item.card.view(width: item.contentSize.width)
        if cardView !== view {
            if cardView?.superview === self {
                cardView?.removeFromSuperview()
            }
            cardView = view
        }
        if view.superview !== self {
            addSubview(view)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? ChatCompactEmbeddedCardItem else { return }
        cardView?.frame = NSRect(origin: NSPoint(x: item.contentLeft, y: ChatCompactEmbeddedCardItem.verticalInset), size: item.contentSize)
    }
}
