import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import Localization
import LocalAnimations
import SelectPeersUI
import AlertsUI
import LockdownMode
import ChatUI

extension PeerInfoController {
    func refreshBotProfileWidgetChrome() {
        guard isLoaded() else {
            return
        }
        let peerView = self.peerView.with { $0 }
        let user = peerView.flatMap { peerViewMainPeer($0) } as? TelegramUser
        let cached = peerView?.cachedData as? CachedUserData
        let infoState = _userArguments.state as? UserInfoState
        var widget: BotProfileWidget?
        if botProfileWidgetApiIsAvailable, let user, user.isBot, threadInfo == nil, state != .Edit, infoState?.editingState == nil {
            widget = cached?.botProfileWidget
        }
        let hasWidget = widget != nil
        let shown = hasWidget && infoState?.showsBotInfo != true && LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never
        let title: (title: String, status: String?)? = shown ? user.map { ($0.displayTitle, $0.addressName.flatMap { "@" + $0 }) } : nil
        let changed = shown != (botProfileWidgetTitle != nil) || title?.title != botProfileWidgetTitle?.title || title?.status != botProfileWidgetTitle?.status
        botProfileWidgetTitle = title

        if hasWidget, botProfileMoreButton == nil {
            let button = stackedBar.addButton(image: theme.icons.chatActions, handler: nil)
            button.contextMenu = { [weak self] in
                return self?.botProfileWidgetMenu()
            }
            botProfileMoreButton = button
        }
        if let button = botProfileMoreButton {
            button.set(image: theme.icons.chatActions, for: .Normal)
            stackedBar.set(hidden: !hasWidget, for: button)
        }
        if shown {
            set(editable: false)
        }
        if shown, let peerView {
            let bar: BotProfileWidgetTitleBar
            if let current = botProfileWidgetTitleBar {
                bar = current
            } else {
                bar = BotProfileWidgetTitleBar(controller: self)
                bar.openChat = { [weak self] in
                    self?.openBotProfileWidgetChat()
                }
                bar.horizontalLimits = { [weak self] in
                    return self?.botProfileWidgetPillLimits() ?? (minX: 0, maxX: 0)
                }
                botProfileWidgetTitleBar = bar
            }
            bar.update(peerView: peerView, context: context)
        }
        let showsInfo = infoState?.showsBotInfo == true
        let toggled = hasWidget && botProfileWidgetShowsInfo != nil && botProfileWidgetShowsInfo != showsInfo && genericView.window != nil
        botProfileWidgetShowsInfo = hasWidget ? showsInfo : nil
        genericView.setCard(inset: shown ? BotProfileWidgetPolicy.cardInset : 0, cornerRadius: shown ? BotProfileWidgetPolicy.cardCornerRadius : 0, transition: toggled ? .animated(duration: 0.25, curve: .easeInOut) : .immediate)
        updateBotProfileWidgetActionBar(user: shown ? user : nil, widget: widget, isBlocked: cached?.isBlocked ?? false)
        if changed {
            applyBotProfileWidgetScrollState(shown)
            requestUpdateCenterBar()
            showBotProfileWidgetCenterBar(shown ? botProfileWidgetTitleBar : nil)
        }
    }

    private func updateBotProfileWidgetActionBar(user: TelegramUser?, widget: BotProfileWidget?, isBlocked: Bool) {
        guard let user, let widget else {
            genericView.botProfileWidgetActionBar = nil
            return
        }
        if botProfileWidgetChatDisposable == nil {
            let disposable = MetaDisposable()
            botProfileWidgetChatDisposable = disposable
            disposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TopMessage(id: user.id))
            |> map { $0 == nil }
            |> distinctUntilChanged
            |> deliverOnMainQueue).start(next: { [weak self] isEmpty in
                self?.botProfileWidgetChatIsEmpty = isEmpty
                self?.refreshBotProfileWidgetChrome()
            }))
        }
        let bar: BotProfileWidgetActionBar
        if let current = genericView.botProfileWidgetActionBar {
            bar = current
        } else {
            bar = BotProfileWidgetActionBar(frame: .zero)
            bar.perform = { [weak self] phase in
                self?.performBotProfileWidgetAction(phase)
            }
            genericView.botProfileWidgetActionBar = bar
        }
        let hasMainApp = user.botInfo?.flags.contains(.hasWebApp) == true
        bar.update(phase: botProfileWidgetChatIsEmpty.map { BotProfileWidgetPolicy.phase(canQuery: widget.canQuery, chatIsEmpty: $0, isBlocked: isBlocked, hasMainApp: hasMainApp) })
    }

    private func performBotProfileWidgetAction(_ phase: BotProfileWidgetPhase) {
        switch phase {
        case .start:
            startBotProfileWidgetBot(unblock: false)
        case .restart:
            startBotProfileWidgetBot(unblock: true)
        case .openApp:
            _userArguments.openApp()
        case .message:
            openBotProfileWidgetChat()
        }
    }

    private func startBotProfileWidgetBot(unblock: Bool) {
        guard !botProfileWidgetIsStarting else {
            return
        }
        botProfileWidgetIsStarting = true
        let context = self.context
        let start = context.engine.messages.requestStartBot(botPeerId: peerId, payload: nil) |> castError(BlockedPeersContextRemoveError.self)
        let request: Signal<Void, BlockedPeersContextRemoveError>
        if unblock {
            let unblocked = context.blockedPeersContext.remove(peerId: peerId) |> map { _ -> Void in () }
            request = showModalProgress(signal: unblocked |> then(start) |> afterDisposed { [weak self] in
                Queue.mainQueue().async {
                    self?.botProfileWidgetIsStarting = false
                }
            }, for: context.window)
        } else {
            request = start
        }
        _ = (request |> deliverOnMainQueue).start(error: { [weak self] _ in
            self?.botProfileWidgetIsStarting = false
            alert(for: context.window, info: strings().unknownError)
        }, completed: { [weak self] in
            self?.botProfileWidgetIsStarting = false
        })
    }

    private func openBotProfileWidgetChat() {
        if let navigation = navigationController, let chat = navigation.previousController as? ChatController<Context>, chat.chatLocation.peerId == peerId, chat.chatLocation.threadId == nil {
            navigation.back()
        } else {
            _userArguments.peerChat(peerId)
        }
    }

    private func botProfileWidgetMenu() -> ContextMenu? {
        guard let peerView = self.peerView.with({ $0 }), let user = peerViewMainPeer(peerView) as? TelegramUser else {
            return nil
        }
        let cached = peerView.cachedData as? CachedUserData
        let isMuted = peerView.notificationSettings?.isRemovedFromTotalUnreadCount(default: false) ?? false
        let showsInfo = (_userArguments.state as? UserInfoState)?.showsBotInfo == true
        let items = BotProfileWidgetPolicy.menuItems(isSelf: user.id == context.peerId, isMuted: isMuted, isBlocked: cached?.isBlocked ?? false, hasUsername: user.addressName?.isEmpty == false, canInvite: canInviteUsersToBot(user), showsInfo: showsInfo)
        let menu = ContextMenu(betterInside: true)
        for item in items {
            let title: String
            let animation: MenuAnimation
            switch item {
            case .viewInfo:
                title = strings().botProfileWidgetViewInfo
                animation = .menu_show_info
            case .viewWidget:
                title = strings().botProfileWidgetViewWidget
                animation = .menu_apps
            case .openChat:
                title = strings().botProfileWidgetOpenChat
                animation = .menu_show_message
            case .search:
                title = strings().botProfileWidgetSearch
                animation = .menu_search
            case let .mute(muted):
                title = muted ? strings().peerInfoActionUnmute : strings().peerInfoActionMute
                animation = muted ? .menu_unmuted : .menu_mute
            case .invite:
                title = strings().botProfileWidgetInviteToBot
                animation = .menu_add_member
            case .share:
                title = strings().peerInfoActionShare
                animation = .menu_forward
            case let .stopBot(blocked):
                title = blocked ? strings().peerInfoRestartBot : strings().botProfileWidgetStopBot
                animation = .menu_restrict
            case .privacyPolicy:
                title = strings().botProfileWidgetPrivacyPolicy
                animation = .menu_show_info
            case .report:
                title = strings().peerInfoActionReport
                animation = .menu_report
            }
            let menuItem = ContextMenuItem(title, handler: { [weak self] in
                self?.performBotProfileWidgetMenu(item, user: user, cached: cached)
            }, itemImage: animation.value)
            if case .stopBot = item {
                menuItem.itemMode = .destruct
                menu.addItem(ContextSeparatorItem())
            }
            menu.addItem(menuItem)
        }
        return menu
    }

    private func performBotProfileWidgetMenu(_ item: BotProfileWidgetMenuItem, user: TelegramUser, cached: CachedUserData?) {
        let arguments: UserInfoArguments<Context> = _userArguments
        switch item {
        case .viewInfo:
            arguments.showBotInfo()
        case .viewWidget:
            arguments.showBotWidget()
        case .openChat:
            openBotProfileWidgetChat()
        case .search:
            arguments.botSearch()
        case let .mute(isMuted):
            arguments.toggleNotifications(isMuted)
        case .invite:
            presentBotInvitePicker(context: context, window: context.window, bot: user)
        case .share:
            if let username = user.addressName {
                arguments.botShare(username)
            }
        case let .stopBot(isBlocked):
            arguments.updateBlocked(peer: user, !isBlocked, true)
        case .privacyPolicy:
            if let url = BotProfileWidgetPolicy.privacyPolicyURL(cached?.botInfo?.privacyPolicyUrl) {
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: "Open Link?", information: url.absoluteString, action: "Open Link", blockedInformation: "Links are blocked by your Lockdown Mode settings.") { confirmed in //TODOLANG
                    if confirmed { NSWorkspace.shared.open(url) }
                }
            } else {
                arguments.botPrivacy()
            }
        case .report:
            arguments.reportBot()
        }
    }
}
