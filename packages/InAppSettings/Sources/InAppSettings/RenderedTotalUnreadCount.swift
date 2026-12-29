import SwiftSignalKit
import TelegramCore

public enum RenderedTotalUnreadCountType {
    case raw
    case filtered
}

public func renderedTotalUnreadCount(accountManager: AccountManager<TelegramAccountManagerTypes>, engine: TelegramEngine) -> Signal<(Int32, RenderedTotalUnreadCountType), NoError> {
    let unreadCountsKey = EngineRawPostboxViewKey.unreadCounts(items: [.total(nil)])
    return combineLatest(appNotificationSettings(accountManager: accountManager), engine.account.postbox.combinedView(keys: [unreadCountsKey]))
        |> map { inAppSettings, view -> (Int32, RenderedTotalUnreadCountType) in
            let totalUnreadState: EngineChatListTotalUnreadState
            if let value = view.views[unreadCountsKey] as? EngineRawUnreadMessageCountsView, let (_, total) = value.total() {
                totalUnreadState = total
            } else {
                totalUnreadState = EngineChatListTotalUnreadState(absoluteCounters: [:], filteredCounters: [:])
            }
            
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
