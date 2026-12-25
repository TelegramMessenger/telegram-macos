import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramScreenBackend
import TelegramTheme
import InputDataUI
import LoomCore
import LockdownDialogs
import LockdownMode
import PlatformServices

extension PeerInfoSession {
    func refreshBotProfileWidgetChrome() {
        guard isLoaded() else {
            return
        }
        let peerView = self.peerView.with { $0 }
        let user = peerView.flatMap { peerViewMainPeer($0) } as? TelegramUser
        let cached = peerView?.cachedData as? CachedUserData
        let hasCachedWidget = cached?.botProfileWidget != nil
        guard hasCachedWidget || botProfileWidgetTitle != nil || botProfileHasWidget || botProfileWidgetShowsInfo != nil else { return }
        let infoState = _userArguments.state as? UserInfoState
        let chrome = PeerInfoStructure.record("chrome", [
            "api": .bool(botProfileWidgetApiIsAvailable), "bot": .bool(user?.isBot == true),
            "cached": .bool(hasCachedWidget), "thread": .bool(threadInfo != nil),
            "controllerEditing": .bool(state == .Edit), "draft": .bool(infoState?.editingState != nil),
            "showsInfo": .bool(infoState?.showsBotInfo == true), "inWindow": .bool(surface.window != nil),
            "webRestricted": .bool(LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never),
            "title": user.map { .string($0.displayTitle) } ?? .null, "address": user?.addressName.map(Value.string) ?? .null,
            "previousTitle": botProfileWidgetTitle.map { .string($0.title) } ?? .null,
            "previousStatus": botProfileWidgetTitle?.status.map(Value.string) ?? .null,
            "previousShowsInfo": botProfileWidgetShowsInfo.map(Value.bool) ?? .null,
            "cardInset": .double(Double(BotProfileWidgetPolicy.cardInset)),
            "cardCornerRadius": .double(Double(BotProfileWidgetPolicy.cardCornerRadius)),
        ], document: "peer.info.widget-policy")
        let hasWidget = chrome["available"] == .bool(true)
        let shown = chrome["shown"] == .bool(true)
        let title = chrome["title"]?.asString.map { ($0, chrome["status"]?.asString) }
        botProfileWidgetTitle = title

        botProfileHasWidget = hasWidget
        if shown {
            set(editable: false)
        }
        if shown, let peerView {
            if botProfileWidgetTitleBar == nil {
                botProfileWidgetTitleBar = BotProfileWidgetTitleBar(context: context, navigation: surface.navigationBar) { [weak self] in
                    guard let self else { return }
                    self._userArguments.peerChat(self.peerId)
                }
            }
            botProfileWidgetTitleBar?.update(peerView: peerView, addressStatus: chrome["addressStatus"]?.asString, context: context)
        }
        botProfileWidgetShowsInfo = chrome["showsInfo"] == .null ? nil : chrome["showsInfo"] == .bool(true)
        let duration = chrome["duration"]?.asFiniteDouble ?? 0
        surface.setCard(inset: chrome.dimension("cardInset"), cornerRadius: chrome.dimension("cardCornerRadius"),
                            transition: duration > 0 ? .animated(duration: duration, curve: .easeInEaseOut) : .immediate)
        if chrome["changed"] == .bool(true) {
            applyBotProfileWidgetScrollState(shown)
            requestUpdateCenterBar()
            showBotProfileWidgetCenterBar(shown && botProfileWidgetTitleBar != nil)
        }
    }

    func showBotProfileWidgetMenu(_ event: PlatformInputEvent) -> Bool {
        let bar = surface.navigationBar
        let anchor = bar.interactionView(id: "navigation.action.botMore") ?? bar
        guard let peerView = self.peerView.with({ $0 }), let user = peerViewMainPeer(peerView) as? TelegramUser else {
            return false
        }
        let cached = peerView.cachedData as? CachedUserData
        let isMuted = peerView.notificationSettings?.isRemovedFromTotalUnreadCount(default: false) ?? false
        let isBlocked = cached?.isBlocked ?? false
        let data: [String: Value] = [
            "isSelf": .bool(user.id == context.peerId),
            "isMuted": .bool(isMuted),
            "isBlocked": .bool(isBlocked),
            "hasUsername": .bool(user.addressName?.isEmpty == false),
            "showsInfo": .bool((_userArguments.state as? UserInfoState)?.showsBotInfo == true),
        ]
        LoomMenuHost.show("peer.info.botwidget.menu", bundle: .module, data: data, event: event, for: anchor, account: context, options: LoomMenuHost.Options(betterInside: true)) { [weak self] id in
            self?.performBotProfileWidgetMenu(id, user: user, cached: cached, isMuted: isMuted, isBlocked: isBlocked)
        }
        return true
    }

    private func performBotProfileWidgetMenu(_ id: String, user: TelegramUser, cached: CachedUserData?, isMuted: Bool, isBlocked: Bool) {
        let arguments: UserInfoArguments<Context> = _userArguments
        switch id {
        case "viewInfo":
            arguments.showBotInfo()
        case "viewWidget":
            arguments.showBotWidget()
        case "openChat":
            arguments.peerChat(user.id)
        case "search":
            arguments.botSearch()
        case "mute":
            arguments.toggleNotifications(isMuted)
        case "invite":
            LoomPeerPicker.presentBotInvite(context: context, window: context.window, bot: user)
        case "share":
            if let username = user.addressName {
                arguments.botShare(username)
            }
        case "stopBot":
            arguments.updateBlocked(peer: user, !isBlocked, true)
        case "privacyPolicy":
            if let url = BotProfileWidgetPolicy.privacyPolicyURL(cached?.botInfo?.privacyPolicyUrl) {
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                    if confirmed { Platform.current.workspace.open(url) }
                }
            } else {
                arguments.botPrivacy()
            }
        case "report":
            arguments.reportBot()
        default:
            break
        }
    }
}
