import Postbox
import TelegramCore
import TelegramContext

public extension AppAction {
    static var dataUsageClearWidgetStorage: AppAction<PeerId?, Void> { .init("dataUsage.clearWidgetStorage") }
}
