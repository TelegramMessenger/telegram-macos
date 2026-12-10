import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChannelAdminUI
import AudioPlayerUI
import SelectPeersUI
import TelegramMediaUtils

func installChannelAdminUIHooks() {
    var hooks = ChannelAdminUIHooks(messageWithUpdatedTimestamp: channelEventLogMessageWithTimestamp, getAudioPlayer: { context in
        return (context as! AccountContext).sharedContext.getAudioPlayer()
    }, makeInlineAudioPlayerContextObject: { controller, context in
        return InlineAudioPlayerView.ContextObject(controller: controller, context: context as! AccountContext)
    }, showInlineAudioPlayer: { controller, context in
        let context = context as! AccountContext
        let object = InlineAudioPlayerView.ContextObject(controller: controller, context: context)
        context.sharedContext.showInlinePlayer(object)
    })
    hooks.selectAdminCandidate = { context, peerId, title in
        let behavior = peerId.namespace == Namespaces.Peer.CloudGroup ? SelectGroupMembersBehavior(peerId: peerId, limit: 1) : SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, limit: 1)
        return selectModalPeers(window: context.window, context: context, title: title, limit: 1, behavior: behavior) |> map { peerIds in
            guard let adminId = peerIds.first else { return nil }
            return (adminId, behavior.participants[adminId]?.participant)
        }
    }
    hooks.chatMessagePhoto = { account, imageReference, size, scale in
        return chatMessagePhoto(account: account, imageReference: imageReference, toRepresentationSize: size, scale: scale)
    }
    ChannelAdminUIHooks.install(hooks)
}
