import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import Localization
import LocalAnimations
import AlertsUI
import LockdownDialogs
import LockdownMode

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
                let peerId = self.peerId
                bar.openChat = { [weak self] in
                    self?._userArguments.peerChat(peerId)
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
        if changed {
            applyBotProfileWidgetScrollState(shown)
            requestUpdateCenterBar()
            showBotProfileWidgetCenterBar(shown ? botProfileWidgetTitleBar : nil)
        }
    }

    private func botProfileWidgetMenu() -> ContextMenu? {
        guard let peerView = self.peerView.with({ $0 }), let user = peerViewMainPeer(peerView) as? TelegramUser else {
            return nil
        }
        let cached = peerView.cachedData as? CachedUserData
        let isMuted = peerView.notificationSettings?.isRemovedFromTotalUnreadCount(default: false) ?? false
        let showsInfo = (_userArguments.state as? UserInfoState)?.showsBotInfo == true
        let items = BotProfileWidgetPolicy.menuItems(isSelf: user.id == context.peerId, isMuted: isMuted, isBlocked: cached?.isBlocked ?? false, hasUsername: user.addressName?.isEmpty == false, showsInfo: showsInfo)
        let menu = ContextMenu(betterInside: true)
        for item in items {
            let title: String
            let animation: MenuAnimation
            switch item {
            case .viewInfo:
                title = L.botProfileWidget.viewInfo
                animation = .menu_show_info
            case .viewWidget:
                title = L.botProfileWidget.viewWidget
                animation = .menu_apps
            case .openChat:
                title = L.botProfileWidget.openChat
                animation = .menu_show_message
            case .search:
                title = L.botProfileWidget.search
                animation = .menu_search
            case let .mute(muted):
                title = muted ? L.peerInfo.actionUnmute : L.peerInfo.actionMute
                animation = muted ? .menu_unmuted : .menu_mute
            case .invite:
                title = L.botProfileWidget.inviteToBot
                animation = .menu_add_member
            case .share:
                title = L.peerInfo.actionShare
                animation = .menu_forward
            case let .stopBot(blocked):
                title = blocked ? L.peerInfo.restartBot : L.botProfileWidget.stopBot
                animation = .menu_restrict
            case .privacyPolicy:
                title = L.botProfileWidget.privacyPolicy
                animation = .menu_show_info
            case .report:
                title = L.peerInfo.actionReport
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
            arguments.peerChat(user.id)
        case .search:
            arguments.botSearch()
        case let .mute(isMuted):
            arguments.toggleNotifications(isMuted)
        case .invite:
            PeerInfoUIHooks.shared.presentBotInvitePicker(context, context.window, user)
        case .share:
            if let username = user.addressName {
                arguments.botShare(username)
            }
        case let .stopBot(isBlocked):
            arguments.updateBlocked(peer: user, !isBlocked, true)
        case .privacyPolicy:
            if let url = BotProfileWidgetPolicy.privacyPolicyURL(cached?.botInfo?.privacyPolicyUrl) {
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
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
