import AppAnalytics
import Postbox
import TelegramContext

public extension AppAction where Input == (PeerId, AnalyticsContext), Output == Void {
    static var groupsInCommonOpenChat: Self { .init("groupsInCommon.openChat") }
}
