import TelegramContext
import LoomAppKit

public enum WidgetPluginHooks { public static var cards: ((any AccountContextProtocol) -> [LoomScreenHost])? }
