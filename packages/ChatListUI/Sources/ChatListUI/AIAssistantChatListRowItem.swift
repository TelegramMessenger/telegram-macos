import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme

final class AIAssistantChatListRowItem: ChatListRowItem {
    static func readState(_ item: ChatListAIAssistantItem) -> EnginePeerReadCounters? {
        guard item.unread > 0 else {
            return nil
        }
        return EnginePeerReadCounters(state: CombinedPeerReadState(states: [(Namespaces.Message.Cloud, .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 0, count: Int32(item.unread), markedUnread: false))]), isMuted: false)
    }

    private let assistantContext: any AccountContextProtocol

    init(_ initialSize: NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, item: ChatListAIAssistantItem) {
        self.assistantContext = context
        super.init(initialSize, context: context, stableId: stableId, mode: .chat, messages: AIAssistantChatListRowItem.previewMessages(item), index: nil, readState: AIAssistantChatListRowItem.readState(item), pinnedType: .some, renderedPeer: EngineRenderedPeer(peer: item.peer), isContact: true)
    }

    override var isFixedItem: Bool {
        return true
    }

    override var hasRevealState: Bool {
        return false
    }

    override func viewClass() -> AnyClass {
        return AIAssistantChatListRowView.self
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single(ChatListUIHooks.shared.aiAssistantMenuItems(assistantContext))
    }

    private static func previewMessages(_ item: ChatListAIAssistantItem) -> [Message] {
        guard !item.preview.isEmpty else {
            return []
        }
        let peer = item.peer._asPeer()
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: item.timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: item.preview, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return [message]
    }
}

final class AIAssistantChatListRowView: ChatListRowView {
    private let card = CALayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        card.cornerRadius = 10
        if #available(macOS 10.15, *) {
            card.cornerCurve = .continuous
        }
        card.borderWidth = 1
        layer?.insertSublayer(card, at: 0)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        card.frame = bounds.insetBy(dx: 5, dy: 2)
        CATransaction.commit()
    }

    override func updateColors() {
        super.updateColors()
        card.backgroundColor = theme.colors.background.withAlphaComponent(0.4).cgColor
        card.borderColor = theme.colors.border.cgColor
    }
}
