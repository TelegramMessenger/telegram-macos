import InputDataUI
import LoomCore; import LoomUI; import PlatformServices; import ChatCompactRows
import ChatCore
import ChatDrawnRows
import Foundation
import SwiftSignalKit
import TelegramTheme

private let installChatCompactRowsHooksOnce: Void = {
    var hooks = ChatCompactRowsHooks()
    hooks.chatMenuItems = { message, entry, textLayout, interaction in
        chatMenuItems(for: message, entry: entry, textLayout: textLayout, chatInteraction: interaction)
    }
    hooks.activateSticker = { ChatLoomDrawnStickerActions.activate($0) }
    hooks.makeReactionPeerMenuItem = { handler, peer, context, source, time, message, reaction, analyticsContext in
        let artwork: ChatPeerMenuItem.Reaction = switch source {
        case let .builtin(reaction): .builtin(reaction.staticIcon._parse())
        case let .custom(fileId, file): .custom(fileId, file)
        case let .stars(file): .custom(file.fileId.id, file)
        }
        return ChatPeerMenuItem(peer, context: context, artwork: artwork, reaction: reaction, time: time, message: message, analyticsContext: analyticsContext, open: handler)
    }
    Hosts.current.routeFocusedEvents(ChatCompactLoomWidgetItem.focusedEventRoute)
    ChatCompactRowsHooks.shared = hooks
}()

func installChatCompactRowsHooksIfNeeded() {
    _ = installChatCompactRowsHooksOnce
}

extension ChatCompactCardGeometry {
    static func poll(_ card: ChatCompactPollCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: card.contentSize, right: right, captionHeight: 0, reply: reply, reactions: reactions) { content, right in
            card.forceRightLine(content, right: right)
        }
    }
}

extension ChatCompactThinkingLine {
    static func observe(_ item: ChatCompactTextItem, key: Int, owner: ChatLoomDrawnRows, list: ChatLoomHistoryList) {
        observe(stableId: item.stableId, key: key, owner: owner, list: list) { [weak list] in
            (list?.item(for: key) as? ChatCompactTextItem)?.thinkingTick()
        }
    }
}
