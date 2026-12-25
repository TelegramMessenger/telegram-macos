import FeatureScreensUI
import TelegramMedia

func installAudioPlayerUIHooks() {
    var hooks = AudioPlayerUIHooks()
    hooks.focusSearch = { context, text in appDelegate?.activeContext(for: context.account.id)?.bindings.mainViewController?.focusSearch(animated: true, text: text) }
    AudioPlayerUIHooks.install(hooks)
}
