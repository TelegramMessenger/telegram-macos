import Postbox
import TelegramCore
import TelegramContext

public extension AppAction where Input == PeerId?, Output == Void {
    static var dataUsageClearWidgetStorage: Self { .init("dataUsage.clearWidgetStorage") }
}
