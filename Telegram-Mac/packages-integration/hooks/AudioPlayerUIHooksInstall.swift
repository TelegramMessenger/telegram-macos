import LoomAppKit
import FeatureScreensUI
import TelegramMedia
import TelegramContext

extension SharedAccountContext: SharedAudioPlayer {}

func installAudioPlayerUIHooks() {
    var hooks = AudioPlayerUIHooks()
    hooks.gotoMessage = { context, message in
        openOrFocusChat(context.concrete, peerId: message.id.peerId, messageId: message.id, scrollState: .center(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: 0), useNavigate: true)
    }
    hooks.endInlinePlayer = { context, animated in context?.concrete.sharedContext.endInlinePlayer(animated: animated) }
    hooks.getAudioPlayer = { APController.current($0) }
    hooks.showInlinePlayer = showInlineAudioPlayer
    hooks.focusSearch = { context, text in appDelegate?.activeContext(for: context.account.id)?.bindings.mainViewController?.focusSearch(animated: true, text: text) }
    AudioPlayerUIHooks.install(hooks)
}
