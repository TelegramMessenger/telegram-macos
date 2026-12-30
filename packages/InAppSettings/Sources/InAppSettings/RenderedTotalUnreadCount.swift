import SwiftSignalKit
import TelegramCore

public enum RenderedTotalUnreadCountType {
    case raw
    case filtered
}

public func renderedTotalUnreadCount(accountManager: AccountManager<TelegramAccountManagerTypes>, engine: TelegramEngine) -> Signal<(Int32, RenderedTotalUnreadCountType), NoError> {
    return combineLatest(appNotificationSettings(accountManager: accountManager), engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TotalReadCounters()))
        |> map { inAppSettings, totalUnreadState -> (Int32, RenderedTotalUnreadCountType) in
            let type: RenderedTotalUnreadCountType
            switch inAppSettings.totalUnreadCountDisplayStyle {
            case .raw:
                type = .raw
            case .filtered:
                type = .filtered
            }
            if inAppSettings.badgeEnabled {
                return (totalUnreadState.count(for: inAppSettings.totalUnreadCountDisplayStyle.category, in: inAppSettings.totalUnreadCountDisplayCategory.statsType, with: inAppSettings.totalUnreadCountIncludeTags), type)
            } else {
                return (0, type)
            }
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs == rhs
        })
}
