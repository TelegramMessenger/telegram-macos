import Cocoa
import LoomCore
import LoomUI
import TelegramCore
import TGUIKit

extension ChatHistoryMessageRow {
    var historyMessageEffect: AvailableMessageEffects.MessageEffect? { entry.additionalData.messageEffect }

    func playHistoryMessageEffect() {
        guard let message else { return }
        chatInteraction.runPremiumScreenEffect(message, isBubbled && isIncoming, false)
    }
}

protocol ChatHistoryStickerMediaRow: ChatHistoryMessageRow {
    var stickerContentType: ChatMediaContentView.Type? { get }
    var stickerContentSize: CGSize { get }
    func updateContent(_ content: ChatMediaContentView, animated: Bool)
}

extension ChatCompactStickerItem: ChatHistoryStickerMediaRow {
    var stickerContentType: ChatMediaContentView.Type? { media.map { ChatLayoutUtils.contentNode(for: $0) } }
    var stickerContentSize: CGSize { geometry.content.size }
}

final class ChatCompactStickerAvatarControl: LoomNativeControl {
    private weak var owner: ChatLoomDrawnRows?
    private weak var item: ChatCompactStickerLocationRow?
    private let key: Int
    let view: NSView

    init(item: ChatCompactStickerLocationRow, owner: ChatLoomDrawnRows, key: Int) {
        self.item = item
        self.owner = owner
        self.key = key
        self.view = ChatHistoryAvatar.makePhotoView(item)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let current = owner?.rowItem?(key) as? ChatCompactStickerLocationRow, current !== item,
              let peer = current.peer, let avatar = view as? ChatAvatarView else { return }
        item = current
        avatar.setPeer(item: current, peer: peer, storyStats: current.entry.additionalData.authorStoryStats, message: current.parent)
    }
}
