import InputDataUI
import LoomCore
import TelegramContext

public enum SettingsNotices {
    public static func show(_ event: String, _ arguments: [Value] = [], context: any AccountContextProtocol, onResult: ((Value) -> Void)? = nil) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
        LoomScreens.notice(.bundled(id: "settings.notices", bundle: .module), environment: environment, account: context, event: event, arguments: arguments, for: context.window, onResult: onResult)
    }
}
