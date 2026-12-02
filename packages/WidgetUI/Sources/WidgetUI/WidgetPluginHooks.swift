import TelegramContext
import TGUIKit

public enum WidgetPluginHooks {
    public static var cards: ((any AccountContextProtocol) -> [ViewController])?
}
