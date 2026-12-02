import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChannelAdminUI
import AudioPlayerUI

func installChannelAdminUIHooks() {
    ChannelAdminUIHooks.install(ChannelAdminUIHooks(messageWithUpdatedTimestamp: { message, timestamp in
        return message.withUpdatedTimestamp(timestamp)
    }, getAudioPlayer: { context in
        return (context as! AccountContext).sharedContext.getAudioPlayer()
    }, makeInlineAudioPlayerContextObject: { controller, context in
        return InlineAudioPlayerView.ContextObject(controller: controller, context: context as! AccountContext)
    }, showInlineAudioPlayer: { controller, context in
        let context = context as! AccountContext
        let object = InlineAudioPlayerView.ContextObject(controller: controller, context: context)
        context.sharedContext.showInlinePlayer(object)
    }))
}
