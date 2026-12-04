import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramContext
import TelegramMediaUtils
import InputDataUI
import LoomCore
import LoomTelegram
import SystemPermissions

enum NotificationsLoomLibrary {
    private final class Holder {
        let context: any AccountContextProtocol
        lazy var store = NotificationPreferencesStore(context)

        init(_ context: any AccountContextProtocol) {
            self.context = context
        }
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let holder = Holder(context)
        libraries.implementSource("notifications.reactions") { _, _, update in
            let disposable = combineLatest(queue: .mainQueue(), reactionSettings(context), appNotificationSettings(accountManager: context.sharedContext.accountManager), context.engine.peers.notificationSoundList()).start(next: { settings, inApp, list in
                update(.record([
                    "loaded": .bool(true),
                    "messages": .string(name(settings.messages)),
                    "showSender": .bool(settings.hideSender != .hide),
                    "sound": .string(localizedPeerNotificationSoundString(sound: effectiveCategorySound(settings.sound), default: inApp.tone, list: list?.sounds)),
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("notifications.setReactions") { args, _ in
            guard let from = args.first.flatMap({ source($0.text) }) else { return }
            updateReactions(context) { current in
                var current = current
                current.messages = from
                return current
            }
        }
        libraries.implementAction("notifications.toggleReactionSender") { _, _ in
            updateReactions(context) { current in
                var current = current
                current.hideSender = current.hideSender == .hide ? .show : .hide
                return current
            }
        }
        libraries.implementAction("notifications.reactionSound") { _, _ in
            let tone: Signal<PeerMessageSound, NoError> = reactionSettings(context) |> map { effectiveCategorySound($0.sound) }
            let updateTone: (PeerMessageSound) -> Void = { sound in
                updateReactions(context) { current in
                    var current = current
                    current.sound = sound
                    return current
                }
            }
            LoomScreens.open("settings.notificationsound", context: context, native: ["tone": tone, "updateTone": updateTone], presentation: .push)
        }
        libraries.implementSource("notifications.preferences") { _, _, update in
            let store = holder.store
            let disposable = store.preferences.start(next: { update($0) })
            return { disposable.dispose() }
        }
        libraries.implementAction("notifications.toggle") { args, _ in
            guard let key = args.first?.text else { return }
            holder.store.toggle(key)
        }
        libraries.implementAction("notifications.tone") { _, _ in
            LoomScreens.open("settings.notificationsound", context: context, presentation: .push)
        }
        libraries.implementAction("notifications.openCategory") { args, _ in
            let store = holder.store
            guard let category = args.first.map(\.text).flatMap(NotificationSettingsCategory.init(rawValue:)) else { return }
            if let controller = LoomScreens.controller(
                "settings.notificationcategory",
                context: context,
                state: ["stories": .bool(category == .stories), "focus": .string("")],
                native: ["category": category, "exceptionsContext": store.exceptions]
            ) as? LoomScreenController {
                controller.titleText = category.title
                context.bindings.rootNavigation().push(controller)
            }
        }
        libraries.implementAction("notifications.openReactions") { _, _ in
            LoomScreens.open("settings.reactionnotifications", context: context, presentation: .push)
        }
        libraries.implementAction("notifications.resetAll") { _, _ in
            let store = holder.store
            store.exceptions.removeAll()
            _ = resetPeerNotificationSettings(network: context.account.network).start()
        }
        libraries.implementAction("notifications.openSystemSettings") { _, _ in
            openSystemSettings(.notifications)
        }
        return libraries
    }

    private static func reactionSettings(_ context: any AccountContextProtocol) -> Signal<PeerReactionNotificationSettings, NoError> {
        return globalNotificationSettings(postbox: context.account.postbox) |> map { $0.reactionSettings } |> distinctUntilChanged
    }

    private static func updateReactions(_ context: any AccountContextProtocol, _ f: @escaping (PeerReactionNotificationSettings) -> PeerReactionNotificationSettings) {
        _ = updateGlobalNotificationSettingsInteractively(postbox: context.account.postbox, { settings in
            var settings = settings
            settings.reactionSettings = f(settings.reactionSettings)
            return settings
        }).start()
    }

    private static func name(_ source: PeerReactionNotificationSettings.Sources) -> String {
        switch source {
        case .everyone:
            return "everyone"
        case .contacts:
            return "contacts"
        case .nobody:
            return "nobody"
        }
    }

    private static func source(_ name: String) -> PeerReactionNotificationSettings.Sources? {
        switch name {
        case "everyone":
            return .everyone
        case "contacts":
            return .contacts
        case "nobody":
            return .nobody
        default:
            return nil
        }
    }
}

private final class NotificationPreferencesStore {
    private struct Session: Equatable {
        var session: RecentAccountSession?
        var acceptSecretChats = false
        var acceptCalls = false
    }

    let exceptions: NotificationExceptionsContext
    private let context: any AccountContextProtocol
    private let session = ValuePromise(Session(), ignoreRepeated: true)
    private let sessionValue = Atomic(value: Session())
    private let inAppSounds = ValuePromise(FastSettings.inAppSounds, ignoreRepeated: true)
    private let disposable = MetaDisposable()

    init(_ context: any AccountContextProtocol) {
        self.context = context
        self.exceptions = NotificationExceptionsContext(context: context)
        disposable.set(context.activeSessionsContext.state.start(next: { [weak self] state in
            self?.updateSession { current in
                var current = current
                current.session = state.sessions.first(where: { $0.isCurrent })
                current.acceptCalls = current.session?.flags.contains(.acceptsIncomingCalls) ?? false
                current.acceptSecretChats = current.session?.flags.contains(.acceptsSecretChats) ?? false
                return current
            }
        }))
    }

    deinit {
        disposable.dispose()
    }

    private func updateSession(_ f: (Session) -> Session) {
        session.set(sessionValue.modify(f))
    }

    var preferences: Signal<Value, NoError> {
        let accountManager = context.sharedContext.accountManager
        let accounts = context.sharedContext.activeAccountsWithInfo |> map { $0.accounts.count > 1 } |> distinctUntilChanged
        let denied = (AppActions.perform(.notificationAuthorizationStatus, context) ?? .single(.authorized)) |> map { $0 == .denied } |> distinctUntilChanged
        let base = combineLatest(queue: .mainQueue(), appNotificationSettings(accountManager: accountManager), globalNotificationSettings(postbox: context.account.postbox), exceptions.exceptions, accounts, denied, context.engine.peers.notificationSoundList())
        return combineLatest(queue: .mainQueue(), base, session.get(), inAppSounds.get()) |> map { base, session, inAppSounds -> Value in
            let (settings, global, exceptions, accounts, denied, soundList) = base
            func category(_ category: NotificationSettingsCategory) -> Value {
                let count = exceptions.filter { $0.hasCustomSettings(for: category) }.count
                if case .stories = category {
                    let mute: String
                    switch global.privateChats.storySettings.mute {
                    case .default: mute = "default"
                    case .muted: mute = "muted"
                    case .unmuted: mute = "unmuted"
                    }
                    return .record(["mute": .string(mute), "exceptions": .int(count)])
                }
                return .record(["on": .bool(category.messageSettings(global).enabled), "exceptions": .int(count)])
            }
            return .record([
                "loaded": .bool(true),
                "denied": .bool(denied),
                "accounts": .bool(accounts),
                "allAccounts": .bool(settings.notifyAllAccounts),
                "enabled": .bool(settings.enabled),
                "previews": .bool(settings.displayPreviews),
                "tone": .string(localizedPeerNotificationSoundString(sound: settings.tone, list: soundList?.sounds)),
                "attention": .bool(settings.requestUserAttention),
                "inFocus": .bool(!settings.showNotificationsOutOfFocus),
                "inAppSounds": .bool(inAppSounds),
                "badge": .bool(settings.badgeEnabled),
                "groups": .bool(settings.totalUnreadCountIncludeTags.contains(.group)),
                "channels": .bool(settings.totalUnreadCountIncludeTags.contains(.channel)),
                "countMessages": .bool(settings.totalUnreadCountDisplayCategory == .messages),
                "contactsJoined": .bool(global.contactsJoined),
                "session": .bool(session.session != nil),
                "secretChats": .bool(session.acceptSecretChats),
                "calls": .bool(session.acceptCalls),
                "categories": .record([
                    "privateChats": category(.privateChats),
                    "groupChats": category(.groupChats),
                    "channels": category(.channels),
                    "stories": category(.stories),
                    "reactions": .record(["on": .bool(global.reactionSettings.messages != .nobody)]),
                ]),
            ])
        }
    }

    func toggle(_ key: String) {
        let accountManager = context.sharedContext.accountManager
        func update(_ f: @escaping (InAppNotificationSettings) -> InAppNotificationSettings) {
            _ = updateInAppNotificationSettingsInteractively(accountManager: accountManager, f).start()
        }
        func toggleTag(_ tag: PeerSummaryCounterTags) {
            update { value in
                var tags = value.totalUnreadCountIncludeTags
                if tags.contains(tag) {
                    tags.remove(tag)
                } else {
                    tags.insert(tag)
                }
                return value.withUpdatedTotalUnreadCountIncludeTags(tags)
            }
        }
        switch key {
        case "allAccounts":
            update { $0.withUpdatedNotifyAllAccounts(!$0.notifyAllAccounts) }
        case "enabled":
            update { $0.withUpdatedEnables(!$0.enabled) }
        case "previews":
            update { $0.withUpdatedDisplayPreviews(!$0.displayPreviews) }
        case "attention":
            update { $0.withUpdatedRequestUserAttention(!$0.requestUserAttention) }
        case "inFocus":
            update { $0.withUpdatedSnoof(!$0.showNotificationsOutOfFocus) }
        case "badge":
            update { $0.withUpdatedBadgeEnabled(!$0.badgeEnabled) }
        case "groups":
            toggleTag(.group)
        case "channels":
            toggleTag(.channel)
        case "countMessages":
            update { $0.withUpdatedTotalUnreadCountDisplayCategory($0.totalUnreadCountDisplayCategory == .messages ? .chats : .messages) }
        case "inAppSounds":
            let value = !FastSettings.inAppSounds
            FastSettings.toggleInAppSouds(value)
            inAppSounds.set(value)
        case "contactsJoined":
            _ = updateGlobalNotificationSettingsInteractively(postbox: context.account.postbox, { settings in
                var settings = settings
                settings.contactsJoined = !settings.contactsJoined
                return settings
            }).start()
        case "secretChats":
            updateSession { current in
                var current = current
                current.acceptSecretChats = !current.acceptSecretChats
                return current
            }
            let current = sessionValue.with { $0 }
            if let session = current.session {
                _ = context.activeSessionsContext.updateSessionAcceptsSecretChats(session, accepts: current.acceptSecretChats).start()
            }
        case "calls":
            updateSession { current in
                var current = current
                current.acceptCalls = !current.acceptCalls
                return current
            }
            let current = sessionValue.with { $0 }
            if let session = current.session {
                _ = context.activeSessionsContext.updateSessionAcceptsIncomingCalls(session, accepts: current.acceptCalls).start()
            }
        default:
            break
        }
    }
}
