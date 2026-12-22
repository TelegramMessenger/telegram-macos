import TelegramContext
import LoomUI

public enum WidgetPluginHooks { public static var cards: ((any AccountContextProtocol) -> [LoomScreenHost])? }
