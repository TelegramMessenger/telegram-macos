import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AudioPlayerUI
import AudioPlayerCore
import ChatUI

func installAudioPlayerUIHooks() {
    AudioPlayerUIHooks.install(AudioPlayerUIHooks(gotoMessage: { context, message in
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
    }))
}
