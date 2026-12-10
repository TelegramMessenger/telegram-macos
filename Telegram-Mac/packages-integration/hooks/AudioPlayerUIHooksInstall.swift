import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AudioPlayerUI
import AudioPlayerCore
import ChatHistoryModel
import ChatUI
import TelegramMediaUtils

func installAudioPlayerUIHooks() {
    AudioPlayerCoreHooks.install(AudioPlayerCoreHooks(
        confirmLockdownFileAction: { file, window, title, information, action, completion in
            confirmLockdownFileAction(file, for: window, scope: .extended, title: title, information: information, action: action, completion: completion)
        },
        restrictsExtendedAutomaticMedia: {
            LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended)
        },
        allowsExtendedLockdownFile: { file in
            lockdownFileRule(file, scope: .extended) == .allow
        }
    ))
    var hooks = AudioPlayerUIHooks(gotoMessage: { context, message in
        let context = context.concrete
        if let controller = context.bindings.rootNavigation().controller as? ChatController, controller.chatInteraction.peerId == message.id.peerId {
            controller.chatInteraction.focusMessageId(nil, .init(messageId: message.id, string: nil), .center(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: 0))
        } else {
            navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(message.id.peerId), focusTarget: .init(messageId: message.id))
        }
    }, showChatPlayerList: { _, controller, _, message, window in
        if let playlist = audioPlayerListLoomController(context: controller.context, player: controller, source: .chat(message.id.peerId, MessageIndex(message), controller.messages), messageFilter: controller.messageFilter) {
            showModal(with: playlist, for: window)
        }
    }, showProfilePlayerList: { _, controller, _, reference, window in
        if let playlist = audioPlayerListLoomController(context: controller.context, player: controller, source: .profile(controller.peer, reference.media, controller.currentState, controller.profileMusicContext)) {
            showModal(with: playlist, for: window)
        }
    }, endInlinePlayer: { context, animated in
        context?.concrete.sharedContext.endInlinePlayer(animated: animated)
    }, getAudioPlayer: { context in
        return (context as! AccountContext).sharedContext.getAudioPlayer()
    }, focusSearch: { context, text in
        appDelegate?.activeContext(for: context.account.id)?.bindings.mainViewController.focusSearch(animated: true, text: text)
    })
    hooks.enqueueMedia = { file, context, peerId in
        _ = Sender.enqueue(media: file, context: context, peerId: peerId, replyId: nil, threadId: nil).start()
    }
    hooks.musicHistoryView = { context, peerId, index, count, side, chatLocationInput in
        let anchor = MessageHistoryAnchorIndex.message(index)
        let location = ChatHistoryLocation.Navigation(index: anchor, anchorIndex: anchor, count: count, side: side)
        return chatHistoryViewForLocation(location, context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: .tag(.music), additionalData: [], chatLocationInput: chatLocationInput)
        |> map { update in
            switch update {
            case .Loading:
                return .loading
            case let .HistoryView(view, _, _, _):
                return .history(earlierId: view.earlierId, laterId: view.laterId, messages: view.entries.map(\.message))
            }
        }
    }
    AudioPlayerUIHooks.install(hooks)
}
