import Cocoa
import Postbox
import HostedRows
import TGUIKit
import ChatHistoryModel
import TelegramCore
import TelegramTheme
import TelegramContext

protocol ChatHistoryMessageRow: HostedRowItem, ChatMediaParentRowItem {
    var entry: ChatHistoryEntry { get }
    var message: Message? { get }
    var messages: [Message] { get }
    var firstMessage: Message? { get }
    var lastMessage: Message? { get }
    var isIncoming: Bool { get }
    var renderType: ChatItemRenderType { get }
    var itemType: ChatItemType { get }
    var isBubbled: Bool { get }
    var presentation: TelegramPresentationTheme { get }
    var hasBubble: Bool { get }
    var isSharable: Bool { get }
    var canHasFloatingPhoto: Bool { get }
    var historyChannelCommentButton: Bool? { get }
    var draftLiftAnchor: HostedRowResizeAnchor? { get set }
    var isSelectedMessage: Bool { get }
    var historyRowActions: ChatHistoryRowActions { get }
    var canReact: Bool { get }
    var historyEffectContentSize: CGSize { get }
    var context: any AccountContextProtocol { get }
    func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio?
    var visualLayout: ChatHistoryVisualLayout? { get }
    var compactReply: ChatCompactReply? { get }
    func toggleSelect()
    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect
    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout?
}

extension ChatHistoryMessageRow {
    var peer: Peer? { chatInteraction.peer }
    var canReact: Bool {
        guard let message, message.peers[message.id.peerId] != nil, !entry.isFakeMessage,
              !chatInteraction.isPeerSavedMessages, message.activeEphemeralReplacementMessage == nil, message.adAttribute == nil,
              message.id.namespace == Namespaces.Message.Cloud else { return false }
        return ChatHistoryRowActions.reactionPermission(for: message, interaction: chatInteraction)()
    }
    func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio? { nil }
    var visualLayout: ChatHistoryVisualLayout? { nil }
    var compactReply: ChatCompactReply? { nil }
    var historyEffectContentSize: CGSize { .zero }

    func historyResizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        if let draftLiftAnchor {
            return draftLiftAnchor
        }
        guard let previous = previous as? ChatHistoryMessageRow, message != nil, previous.message != nil, canBeAnchor, previous.canBeAnchor, abs(height - previous.height) > 0.5, let table = previous.chatHistory else {
            return nil
        }
        if table.isAtBottom {
            return .bottom(oldHeight: previous.height, newHeight: height)
        }
        return .top
    }
}
