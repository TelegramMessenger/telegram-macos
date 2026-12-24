import PlatformServices
import Foundation
import HostedRows
import LoomCore; import LoomUI; import FoundationUtils
import ChatMessageContent
import Postbox
import TelegramCore
import TelegramTheme
import InputDataUI

extension ChatControllerView {
    func updateEmptyHistory(_ presentation: TelegramPresentationTheme) {
        let size = history.frame.size
        if let paid = ChatEmptyPeerItem.paidMessages(chatInteraction: chatInteraction) {
            history.emptyItem = ChatLoomHistoryPaidEmptyItem(size, peer: paid.peer, stars: paid.stars, interaction: chatInteraction, presentation: presentation)
        } else if let text = ChatEmptyPeerItem.compactText(chatInteraction: chatInteraction, presentation: presentation) {
            history.emptyItem = ChatLoomHistoryEmptyPeerItem(size, text: text, interaction: chatInteraction, presentation: presentation)
        } else {
            history.emptyItem = ChatEmptyPeerItem(size, chatInteraction: chatInteraction, theme: presentation)
        }
    }

    func historySearch(_ presentation: ChatPresentationInterfaceState) -> (available: Bool, closePinned: Bool) {
        let mode = chatInteraction.mode
        let user = presentation.mainPeer as? TelegramUser
        let plan = screenLayout?.request("historySearch", [.record([
            "report": .bool(presentation.reportMode != nil), "preview": .bool(mode == .preview),
            "custom": .bool(presentation.chatMode.customChatContents != nil),
            "botForum": .bool(user?.botInfo?.flags.contains(.hasForum) == true),
            "pinned": .bool(mode == .pinned), "threadId": .bool(presentation.chatLocation.threadId != nil),
            "messages": .int(presentation.historyCount ?? 0), "empty": .bool(history.isEmpty),
            "thread": .bool(mode.isThreadMode), "rows": .int(history.count),
            "bubbles": .bool(theme.bubbled), "scheduled": .bool(mode == .scheduled)
        ])])
        return (plan?["available"]?.isTruthy == true, plan?["closePinned"]?.isTruthy == true)
    }

    @discardableResult
    func updateHistorySearch(_ presentation: ChatPresentationInterfaceState, animated: Bool) -> Bool {
        let action = historySearch(presentation)
        bubblesView.updateSearchButton(hidden: !action.available, animated: animated)
        return action.closePinned
    }

    var scroll: ScrollPosition {
        return self.history.scrollPosition().current
    }

    func updateCopyProtection(_ enabled: Bool) {
        guard isCopyProtectionEnabled != enabled else { return }
        isCopyProtectionEnabled = enabled
        protectHistory()
        header.updateCopyProtection(enabled)
    }

    func findItem(by messageId: MessageId) -> HostedRowItem? {
        var found: HostedRowItem? = nil
        self.history.enumerateVisibleItems(with: { item in
            if (item as? ChatHistoryMessageRow)?.message?.id == messageId {
                found = item
            }
            return found == nil
        })
        return found
    }

    func mergeOpeningHistory(_ transition: ChatHistoryTransition, position: ChatHistoryOpeningPosition, appearAnimated: Bool) {
        switch position {
        case let .initial(id, restoredOffset):
            history.mergeOpening(transition, appearAnimated: appearAnimated, id: id, offset: restoredOffset ?? history.contentInsets.top)
        case .remainder:
            history.mergeOpening(transition, appearAnimated: appearAnimated, id: 0, offset: 0, remainder: true)
        }
    }

    func updateHeaderInsets(_ screen: LoomRecord, animated: Bool) {
        history.updateStickInset(screen.number("stick"), animated: animated)
        let content = screen.number("content")
        if history.contentInsets.top != content { history.contentInsets = .init(top: content) }
    }

    func protectHistory() {
        for view in [history.view] + history.mountedViewportAccessories {
            view.protectFromCapture(isCopyProtectionEnabled)
        }
    }
}
