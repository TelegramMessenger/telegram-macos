import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientAlertSettings {
    typealias Manager = AccountManager<TelegramAccountManagerTypes>

    private static let tags: [(id: String, name: String, tag: PeerSummaryCounterTags)] = [("groups", "group", .group), ("channels", "channel", .channel)]

    static func prepare(_ manager: Manager) {
        let _ = manager.transaction { transaction in
            transaction.updateSharedData(ApplicationSharedPreferencesKeys.inAppNotificationSettings) { $0 ?? PreferencesEntry(InAppNotificationSettings.defaultSettings.withUpdatedSnoof(false)) }
        }.start()
    }

    static func fields(_ manager: Manager) -> Signal<[String: Value], NoError> {
        let allowed = Signal<Bool, NoError> { subscriber in
            Platform.current.notifications.authorizationStatus {
                subscriber.putNext($0 != .denied)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
        return combineLatest(appNotificationSettings(accountManager: manager), .single(true) |> then(allowed)) |> map { settings, allowed in
            [
                "authorization": allowed ? "authorized" : "denied", "enabled": .bool(settings.enabled), "previews": .bool(settings.displayPreviews), "attention": .bool(settings.requestUserAttention),
                "showNotificationsOutOfFocus": .bool(settings.showNotificationsOutOfFocus), "badge": .bool(settings.badgeEnabled), "unreadCountCategory": .string("\(settings.totalUnreadCountDisplayCategory)"),
                "unreadTags": .list(tags.filter { settings.totalUnreadCountIncludeTags.contains($0.tag) }.map { .string($0.name) }),
            ]
        }
    }

    static func toggled(_ key: String, _ settings: InAppNotificationSettings) -> InAppNotificationSettings? {
        switch key {
        case "enabled": return settings.withUpdatedEnables(!settings.enabled)
        case "previews": return settings.withUpdatedDisplayPreviews(!settings.displayPreviews)
        case "attention": return settings.withUpdatedRequestUserAttention(!settings.requestUserAttention)
        case "inFocus": return settings.withUpdatedSnoof(!settings.showNotificationsOutOfFocus)
        case "badge": return settings.withUpdatedBadgeEnabled(!settings.badgeEnabled)
        case "countMessages": return settings.withUpdatedTotalUnreadCountDisplayCategory(settings.totalUnreadCountDisplayCategory == .messages ? .chats : .messages)
        default: return tags.first { $0.id == key }.map { settings.withUpdatedTotalUnreadCountIncludeTags(settings.totalUnreadCountIncludeTags.symmetricDifference($0.tag)) }
        }
    }

    static func change(_ manager: Manager, _ update: @escaping (InAppNotificationSettings) -> InAppNotificationSettings?) { let _ = updateInAppNotificationSettingsInteractively(accountManager: manager) { update($0) ?? $0 }.start() }
}
