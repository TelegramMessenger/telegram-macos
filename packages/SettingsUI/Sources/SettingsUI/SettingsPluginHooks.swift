import TelegramContext

public enum SettingsPluginHooks {
    public static var open: ((any AccountContextProtocol) -> Void)?
}
