import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import LoomCore
import LoomTelegram
import LoomUI

final class ChatScreenMonoforumSession {
    weak var view: ChatScreenMonoforumView?
    weak var loomView: LoomView?
    weak var chatInteraction: ChatInteraction?
    var items: [MonoforumItem] = []
    var pinned: [Int64] = []
    var lo = 0
    var selectedId: Int64?
}

enum ChatScreenMonoforumLoomLibrary {
    static func make(_ session: ChatScreenMonoforumSession) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatMonoforum])
        libraries.implementAction("chatMonoforum.toggle") { [weak session] _, _ in
            session?.chatInteraction?.toggleMonoforumState()
        }
        libraries.implementAction("chatMonoforum.select") { [weak session] args, _ in
            guard let session, let chatInteraction = session.chatInteraction, let index = args.first?.asInt else { return }
            if index == 0 {
                chatInteraction.updateChatLocationThread(nil)
            } else if index - 1 < session.items.count {
                let uniqueId = session.items[index - 1].uniqueId
                chatInteraction.updateChatLocationThread(uniqueId == 0 ? nil : uniqueId)
            }
        }
        libraries.implementAction("chatMonoforum.menu") { [weak session] args, _ in
            guard let session, let chatInteraction = session.chatInteraction, let index = args.first?.asInt, let event = session.loomView?.menuEvent else { return }
            let item: MonoforumItem
            if index == 0 {
                if let user = chatInteraction.presentation.mainPeer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum), botInfo.flags.contains(.forumManagedByUser) {
                    item = .init(mode: .newChat)
                } else {
                    item = .init(mode: .allChats)
                }
            } else if index - 1 < session.items.count {
                item = session.items[index - 1]
            } else {
                return
            }
            _ = (chatInteraction.monoforumMenuItems(item) |> deliverOnMainQueue).start(next: { [weak view = session.view] menuItems in
                guard let view, !menuItems.isEmpty else { return }
                ContextMenu.show(items: menuItems, view: view, event: event)
            })
        }
        libraries.implementAction("chatMonoforum.move") { [weak session] args, _ in
            guard let session, let chatInteraction = session.chatInteraction, args.count == 2, let from = args[0].asInt, let to = args[1].asInt, let moved = ChatScreenMonoforum.moved(session.pinned, lo: session.lo, from: from, to: to) else { return }
            session.pinned = moved
            var reordered = session.items
            reordered.move(at: from - 1, to: to - 1)
            _ = chatInteraction.context.engine.peers.setForumChannelPinnedTopics(id: chatInteraction.peerId, threadIds: moved).start()
            session.view?.set(items: reordered, selected: session.selectedId, chatInteraction: chatInteraction, animated: false)
        }
        return libraries
    }
}
