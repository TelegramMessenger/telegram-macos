import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import PeerMediaUI
import AudioPlayerUI

func installPeerMediaUIHooks() {
    PeerMediaUIHooks.install(PeerMediaUIHooks(getAudioPlayer: { context in
        return (context as! AccountContext).sharedContext.getAudioPlayer()
    }, showInlineAudioPlayer: { controller, context in
        let context = context as! AccountContext
        let object = InlineAudioPlayerView.ContextObject(controller: controller, context: context)
        context.sharedContext.showInlinePlayer(object)
    }))
}
