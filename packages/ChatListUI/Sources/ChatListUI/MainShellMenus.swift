import Foundation
import HiddenChats
import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

extension MainShellCore {
    func showChatsMenu(_ event: PlatformInputEvent) {
        let hiddenPeerIds = HiddenChatsContext.context(for: context.account).current.hiddenPeerIds
        let hidden = excludedUnreadCounts(account: context.account, peerIds: hiddenPeerIds) |> take(1)
        let total = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.TotalReadCounters())
        _ = (combineLatest(total, hidden) |> deliverOnMainQueue).start(next: { [weak self] counters, hidden in
            let unread = counters._asCounters().absoluteCounters.values.reduce(Int32(0)) { $0 + $1.messageCount }
            self?.presentChatsMenu(event, unread: unread, excluded: hidden.reduce(0) { $0 + $1.count })
        })
    }

    private func presentChatsMenu(_ event: PlatformInputEvent, unread: Int32, excluded: Int32) {
        guard tabController.current === navigation else { return }
        _ = tabMenus.show("chats", facts: ["unread": .int(Int(unread)), "excluded": .int(Int(excluded))], event: event, context: context) { [context] id in
            guard id.asString == "readAll" else { return }
            LoomAppUI.ask(L.chatList.popoverConfirm, for: context.window) { answer in
                guard answer.ok else { return }
                let hiddenPeerIds = HiddenChatsContext.context(for: context.account).current.hiddenPeerIds
                let predicate = hiddenPeerIds.isEmpty ? nil : chatListFilterPredicate(for: .filter(id: 0, title: .init(text: "", entities: [], enableAnimations: false), emoticon: nil, data: .init(isShared: false, hasSharedLinks: false, categories: .all, excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: .init(), excludePeers: Array(hiddenPeerIds), color: nil)), communityCategories: [:])
                _ = context.engine.messages.markAllChatsAsReadInteractively(items: [(.root, predicate), (.archive, predicate)]).start()
            }
        }
    }

    func showSettingsMenu(_ event: PlatformInputEvent) {
        let shared = context.sharedContext
        let passcode = shared.accountManager.transaction { $0.getAccessChallengeData() != .none }
        let settings = appNotificationSettings(accountManager: shared.accountManager) |> take(1)
        let accounts = shared.activeAccountsWithInfo |> take(1) |> mapToSignal { value -> Signal<([AccountWithInfo], [AccountRecordId: Int32]), NoError> in
            let accounts = value.accounts
            guard !accounts.isEmpty else { return .single(([], [:])) }
            return combineLatest(accounts.map { info in
                accountBadgeCount(info.account, sharedContext: shared) |> take(1) |> map { (info.account.id, $0) }
            }) |> map { (accounts, Dictionary($0, uniquingKeysWith: { first, _ in first })) }
        }
        settingsMenu.set((combineLatest(passcode, settings, accounts) |> deliverOnMainQueue).start(next: { [weak self] passcode, settings, counts in
            self?.presentSettingsMenu(event, accounts: counts.0, passcode: passcode, settings: settings, unread: counts.1)
        }))
    }

    private func presentSettingsMenu(_ event: PlatformInputEvent, accounts: [AccountWithInfo], passcode: Bool, settings: InAppNotificationSettings, unread: [AccountRecordId: Int32]) {
        let facts: [String: Value] = [
            "support": .bool(context.isSupport),
            "current": .string(String(context.account.id.int64)),
            "privateSpace": .bool(HiddenChatsContext.context(for: context.account).isPrivate),
            "accounts": .list(accounts.map { MainTabBarMenus.accountFacts($0, unread: unread) }),
            "passcode": .bool(passcode),
            "dark": .bool(theme.colors.isDark),
            "notificationsEnabled": .bool(settings.enabled), "muted": .bool(settings.muteUntil >= Int32(Date().timeIntervalSince1970)),
        ]
        _ = tabMenus.show("settings", facts: facts, accounts: accounts, event: event, context: context) { [weak self, context] id in
            switch id.asString {
            case "setPasscode":
                guard let self else { return }
                self.tabController.select(index: self.settingsIndex)
                LoomScreens.open("settings.passcode_settings", context: self.context, presentation: .push)
            case "mute", "unmute":
                _ = updateInAppNotificationSettingsInteractively(accountManager: context.sharedContext.accountManager) {
                    id.asString == "mute" ? $0.with(\.muteUntil, Int32(Date().timeIntervalSince1970 + 2 * 60 * 60)) : $0.with(\.enabled, true).with(\.muteUntil, 0)
                }.start()
            case let action?:
                self?.performSettingsAction(action)
            default:
                guard let pair = id.asList, pair.count == 2, let raw = pair[1].asString.flatMap(Int64.init), let account = accounts.first(where: { $0.account.id.int64 == raw && $0.account.id != context.account.id }) else { return }
                context.sharedContext.switchToAccount(id: account.account.id, action: nil)
            }
        }
    }
}
