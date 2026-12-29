import Foundation
import TelegramCore
import HostedRows; import LoomUI
import ChatHistoryModel
import TelegramTheme
import TelegramContext

public protocol ChatHistoryMessageRow: ChatHistoryEntryRow {
    var peer: EngineRawPeer? { get }
    var chatInteraction: ChatInteraction { get }
    var entry: ChatHistoryEntry { get }
    var message: EngineRawMessage? { get }
    var messages: [EngineRawMessage] { get }
    var firstMessage: EngineRawMessage? { get }
    var lastMessage: EngineRawMessage? { get }
    var isIncoming: Bool { get }
    var renderType: ChatItemRenderType { get }
    var itemType: ChatItemType { get }
    var isBubbled: Bool { get }
    var presentation: TelegramPresentationTheme { get }
    var hasBubble: Bool { get }
    var isSharable: Bool { get }
    var canHasFloatingPhoto: Bool { get }
    var historyChannelCommentButton: Bool? { get }
    var isSelectedMessage: Bool { get }
    var historyRowActions: ChatHistoryRowActions { get }
    var historyEffectContentSize: CGSize { get }
    var context: any AccountContextProtocol { get }
    var compactReply: ChatCompactReply? { get }
    func toggleSelect()
    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect
}

public extension ChatHistoryMessageRow {
    var peer: EngineRawPeer? { chatInteraction.peer }
    var message: EngineRawMessage? { firstMessage }
    var lastMessage: EngineRawMessage? { firstMessage }
    var messages: [EngineRawMessage] { firstMessage.map { [$0] } ?? [] }
    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var renderType: ChatItemRenderType { entry.renderType }
    var isBubbled: Bool { renderType == .bubble }
    var hasBubble: Bool { false }
    var isSharable: Bool { false }
    var canHasFloatingPhoto: Bool { false }
    var isSelectedMessage: Bool { !messages.isEmpty && messages.allSatisfy { chatInteraction.presentation.isSelectedMessageId($0.id) } }
    var compactReply: ChatCompactReply? { nil }
    var historyEffectContentSize: CGSize { .zero }

    func toggleSelect() {
        guard let message, isSelectable else { return }
        chatInteraction.withToggledSelectedMessage { $0.withToggledSelectedMessage(message.id) }
    }

    func performSelectionPress() -> Bool {
        guard chatInteraction.presentation.selectionState != nil, isSelectable else { return false }
        toggleSelect()
        return true
    }

    var bubbleGapDelta: CGFloat {
        guard isBubbled else { return 0 }
        if case .Short = itemType { return ChatHistoryMetrics.current.bubbleGapDelta(attachedBelow: true) }
        return ChatHistoryMetrics.current.bubbleGapDelta(attachedBelow: false)
    }

    func historyResizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        guard let previous = previous as? ChatHistoryMessageRow, message != nil, previous.message != nil, canBeAnchor, previous.canBeAnchor, abs(height - previous.height) > 0.5, let table = previous.chatHistory else {
            return nil
        }
        return table.isAtBottom || startsGroup != previous.startsGroup ? .bottom(oldHeight: previous.height, newHeight: height) : .top
    }

    private var startsGroup: Bool {
        switch itemType {
        case let .Full(_, _, header): return header == .normal
        case let .Short(_, _, header): return isBubbled && header == .normal
        }
    }
}

public typealias ChatLoomHistoryMotion = LoomRowMotionPlan

public protocol ChatHistoryEntryRow: HostedRowItem {
    var entry: ChatHistoryEntry { get }
}

public protocol ChatHistorySeparatorEntryRow: ChatHistoryEntryRow {}

public protocol ChatHistoryServiceEntryRow: ChatHistoryEntryRow {}

public protocol ChatVoiceDictation: AnyObject {
    var isActive: Bool { get }
    func dismiss(animated: Bool, keepsRecording: Bool)
}
