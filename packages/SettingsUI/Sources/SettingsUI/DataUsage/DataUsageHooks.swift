import TelegramCore
import TelegramContext

public extension AppAction {
    static var dataUsageClearWidgetStorage: AppAction<EnginePeer.Id?, Void> { .init("dataUsage.clearWidgetStorage") }
}
