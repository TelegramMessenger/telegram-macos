import LoomAppKit
import FeatureScreensUI
import TelegramMedia
import TelegramContext

func appAudioPlayer(_ context: (any AccountContextProtocol)?) -> APController? {
    (context as? AccountContext)?.sharedContext.getAudioPlayer()
}

func installAudioPlayerUIHooks() {
    AudioPlayerUIHooks.install(AudioPlayerUIHooks(gotoMessage: { context, message in
        openOrFocusChat(context.concrete, peerId: message.id.peerId, messageId: message.id, scrollState: .center(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: 0), useNavigate: true)
    }, endInlinePlayer: { context, animated in
        context?.concrete.sharedContext.endInlinePlayer(animated: animated)
    }, getAudioPlayer: appAudioPlayer, focusSearch: { context, text in
        appDelegate?.activeContext(for: context.account.id)?.bindings.mainViewController.focusSearch(animated: true, text: text)
    }))
}
