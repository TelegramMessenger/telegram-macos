import SwiftSignalKit
import TelegramCore

public func renderedTotalUnreadCount(accountManager: AccountManager<TelegramAccountManagerTypes>, engine: TelegramEngine) -> Signal<(Int32, EngineChatListTotalUnreadStateCategory), NoError> {
    return combineLatest(appNotificationSettings(accountManager: accountManager), engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TotalReadCounters()))
        |> map { inAppSettings, totalUnreadState -> (Int32, EngineChatListTotalUnreadStateCategory) in
            let style = inAppSettings.totalUnreadCountDisplayStyle
            guard inAppSettings.badgeEnabled else { return (0, style) }
            let count = totalUnreadState.count(for: style, in: inAppSettings.totalUnreadCountDisplayCategory.statsType, with: inAppSettings.totalUnreadCountIncludeTags)
            return (count, style)
        }
        |> distinctUntilChanged(isEqual: ==)
}
