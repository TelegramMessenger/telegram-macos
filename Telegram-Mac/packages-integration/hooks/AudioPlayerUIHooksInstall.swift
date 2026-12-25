import FeatureScreensUI
import TelegramMedia

extension SharedAccountContext: SharedAudioPlayer {}

func installAudioPlayerUIHooks() {
    var hooks = AudioPlayerUIHooks()
    hooks.endInlinePlayer = { context, animated in context?.concrete.sharedContext.endInlinePlayer(animated: animated) }
    hooks.getAudioPlayer = { APController.current($0) }
    hooks.showInlinePlayer = showInlineAudioPlayer
    hooks.focusSearch = { context, text in appDelegate?.activeContext(for: context.account.id)?.bindings.mainViewController?.focusSearch(animated: true, text: text) }
    AudioPlayerUIHooks.install(hooks)
}
