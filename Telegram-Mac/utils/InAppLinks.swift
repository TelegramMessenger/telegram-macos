import LoomUI
import PlatformServices
import WalletUI
import Foundation
import Colors
import TelegramCore
import TelegramCoreBackend
import Postbox
import SwiftSignalKit
import ThemeSettings
import InputView
import TelegramMedia
import WalletContext
import WebAppUI
import AppAnalytics
import LockdownMode
import SettingsUI
import FeatureNavigation
import InputDataUI
import InviteLinksUI
import LoomCore
import FeatureScreensUI
import ChatModeTypes
import TelegramTheme
import TelegramLinks

import LockdownDialogs
import AuthUI
import CallsUI
import ChatHistoryModel
import ChatListUI

import EntertainmentUI

import PremiumUI
import StarsUI
import TelegramContext
import TelegramUtils

typealias LinkPeerCallback = (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void

private let cachedUrlAuthDomains = Atomic<(config: AppConfiguration, domains: [String])?>(value: nil)

@inline(__always)
private func urlAuthDomains(for appConfiguration: AppConfiguration) -> [String] {
    if let cached = cachedUrlAuthDomains.with({ $0 }), cached.config == appConfiguration {
        return cached.domains
    }
    let domains = linkAuthenticationDomains(in: appConfiguration)
    _ = cachedUrlAuthDomains.swap((appConfiguration, domains))
    return domains
}

private func privateChannel(_ username: String, context: AccountContext) -> Signal<Peer?, NoError>? {
    guard username.hasPrefix(privateTelegramPeerPrefix), let channel = Int64(username.dropFirst(privateTelegramPeerPrefix.count)),
          let id = PeerId._optionalInternalFromInt64Value(channel) else { return nil }
    let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)
    return context.account.postbox.transaction { $0.getPeer(peerId) } |> mapToSignal { peer in
        if let peer {
            return .single(peer)
        }
        return context.engine.peers.findChannelById(channelId: peerId.id._internalGetInt64Value()) |> map { $0?._asPeer() }
    }
}

private func resolveUsernameOrPhoneSignal(username: String, referrer: String?, context: AccountContext) -> Signal<EnginePeer?, NoError> {
    if username.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains) {
        return context.engine.peers.resolvePeerByPhone(phone: username)
    }
    return namedPeer(username, context: context, referrer: referrer)
}

func namedPeer(_ username: String, context: any AccountContextProtocol, referrer: String? = nil) -> Signal<EnginePeer?, NoError> {
    context.engine.peers.resolvePeerByName(name: username, referrer: referrer) |> filter { $0 != .progress } |> map { $0.result }
}

func resolveUsername(username: String, context: AccountContext) -> Signal<Peer?, NoError> {
    if username.hasPrefix(privateTelegramPeerPrefix) {
        guard let peerSignal = privateChannel(username, context: context) else {
            return .single(nil)
        }
        return peerSignal |> deliverOnMainQueue |> map { peer in
            if let channel = peer as? TelegramChannel, channel.participationStatus != .member {
                return nil
            }
            return peer
        }
    }
    return namedPeer(username, context: context) |> map { $0?._asPeer() } |> deliverOnMainQueue
}

struct LinkResolver {
    let context: AccountContext
    let window: PlatformWindow
    let progress: LoomSpinnerBinding?
    let analyticsContext: AnalyticsContext?

    func pending<T, E>(_ signal: Signal<T, E>) -> Signal<T, E> {
        linkProgress(signal, progress: progress, window: window)
    }
}

extension TelegramEngine.Messages {
    func loadChatMessage(_ id: MessageId) -> Signal<Message?, GetMessagesError> {
        getMessagesLoadIfNecessary([id]) |> mapToSignal { result -> Signal<Message?, GetMessagesError> in
            guard case let .result(messages) = result else { return .complete() }
            return .single(messages.first)
        } |> take(1)
    }
}

private extension LinkResolver {
    func contact(_ lookup: Signal<EnginePeer?, NoError>, freeToken: String?, callback: @escaping LinkPeerCallback) {
        _ = pending(lookup).start(next: { peer in
            guard let peer else { LoomAppUI.info(L.alert.userDoesntExists, for: window); return }
            guard let freeToken else { callback(peer.id, true, nil, nil); return }
            openNoPaidMessagesPeer(peer, token: freeToken, callback: callback)
        })
    }

    private func openNoPaidMessagesPeer(_ peer: EnginePeer, token: String, callback: @escaping LinkPeerCallback) {
        guard case let .user(user) = peer, user.botInfo == nil, peer.id != context.peerId else {
            let raw = peer._asPeer()
            callback(peer.id, raw.isChannel || raw.isSupergroup || raw.isBot, nil, nil)
            return
        }
        let importSignal = context.engine.peers.importNoPaidMessagesToken(peerId: peer.id, token: token)
            |> map(Optional.init)
            |> `catch` { error -> Signal<EnginePeer?, ImportNoPaidMessagesTokenError> in
                if case .invalidToken = error { return .single(nil) }
                return .fail(error)
            }
        _ = pending(importSignal).start(next: { updatedPeer in
            callback(peer.id, true, nil, nil)
            if updatedPeer == nil {
                LoomAppUI.toast(L.inAppLinks.freeMessageLinkInvalid, for: window)
            }
        }, error: { _ in
            callback(peer.id, true, nil, nil)
            LoomAppUI.info(L.unscoped.unknownError, for: window)
        })
    }
}

final class InAppLinkOrigin {
    let context: AnalyticsContext?
    private let presentation: AnalyticsPresentation?

    init(_ context: AnalyticsContext?) {
        self.context = context
        self.presentation = context?.beginPresentation()
    }

    func restricting(context: AccountContext, peerId: PeerId) -> InAppLinkOrigin {
        return InAppLinkOrigin(self.context.map {
            Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: $0)
        })
    }

    func perform<T>(_ action: () -> T) -> T {
        let delivery = context?.beginPresentation()
        defer { delivery?.end() }
        return action()
    }

    func preserving<Value, Failure>(_ signal: Signal<Value, Failure>) -> Signal<Value, Failure> {
        return context?.preservingPresentation(signal) ?? signal
    }
}

func linkProgress<T, E>(_ signal: Signal<T, E>, progress: LoomSpinnerBinding?, window: PlatformWindow) -> Signal<T, E> {
    let shown = withLoomSpinner(signal, progress: progress, window: window)
    guard let progress else { return shown }
    return Signal { subscriber in
        let bridge = progress.isActive ? progress.hold() : EmptyDisposable
        let work = shown.start(next: { subscriber.putNext($0) }, error: { error in
            bridge.dispose()
            subscriber.putError(error)
        }, completed: {
            bridge.dispose()
            subscriber.putCompletion()
        })
        let disposable = ActionDisposable {
            bridge.dispose()
            work.dispose()
        }
        progress.bind(disposable)
        return disposable
    }
}

final class InAppLinkDecision {
    private var origin: InAppLinkOrigin?
    private var resolved = false
    private var dismissalScheduled = false

    init(origin: InAppLinkOrigin) {
        self.origin = origin
    }

    func resolve(_ action: () -> Void) {
        guard !resolved, let origin else { return }
        resolved = true
        defer { self.origin = nil }
        origin.perform(action)
    }

    func dismissed() {
        guard !dismissalScheduled else { return }
        dismissalScheduled = true
        DispatchQueue.main.async {
            self.resolved = true
            self.origin = nil
        }
    }
}

private func confirmExternalLink(window: PlatformWindow, information: String, origin: InAppLinkOrigin, useLoomCaption: Bool, success: @escaping () -> Void, cancel: @escaping () -> Void) {
    let decision = InAppLinkDecision(origin: origin)
    let complete: (Bool) -> Void = { confirmed in
        decision.resolve {
            guard confirmed else {
                cancel()
                return
            }
            guard LockdownMode.effectiveRule(for: .links) != .never else {
                LoomAppUI.toast(L.lockdown.blockedLinks, for: window)
                cancel()
                return
            }
            success()
        }
    }
    origin.perform {
        if LockdownMode.effectiveRule(for: .links) != .allow {
            confirmLockdownCategory(for: window, category: .links, title: L.inAppLinks.confirmOpenExternalHeader, information: information, action: L.inAppLinks.confirmOpenExternalOK, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: useLoomCaption, completion: complete)
            return
        }
        LoomAppUI.ask(information, title: L.inAppLinks.confirmOpenExternalHeader, ok: L.inAppLinks.confirmOpenExternalOK, plain: true, for: window) { answer in
            complete(answer.ok)
            decision.dismissed()
        }
    }
}


func executeTrackedFeedMessageLink(_ value: Any, progress: LoomSpinnerBinding? = nil, report: @escaping (EngineFeedAction) -> Void) {
    guard let link = value as? inAppLink else { return }
    switch link {
    case .passportUnavailable, .instantView:
        execute(inapp: link, progress: progress)
    default:
        guard link.target.kind != nil else {
            execute(inapp: link, progress: progress)
            return
        }
        let kind: EngineFeedLinkKind = if case .external = link { .external } else { .inApp }
        execute(inapp: link, afterComplete: EngineFeedAction.openLink(kind).reportOnSuccess(report), progress: progress)
    }
}

func showPassportUnavailable(for window: PlatformWindow, cancellationURL: String?) {
    LoomAppUI.info(L.passport.notSupported, for: window) { answer in
        if answer.ok, let cancellationURL {
            execute(inapp: .external(link: cancellationURL, false), window: window)
        }
    }
}

func ambientInlineWait(_ window: PlatformWindow, bound: Bool = false) -> ((Signal<Never, NoError>) -> Signal<Never, NoError>)? {
    guard let progress = LoomSpinnerBinding.current else { return nil }
    return { signal in
        Signal { subscriber in
            let work = withLoomSpinner(signal, progress: progress, window: window).start(error: { subscriber.putError($0) }, completed: { subscriber.putCompletion() })
            if bound { progress.bind(work) }
            return work
        }
    }
}

func execute(inapp: inAppLink, window: PlatformWindow? = nil, isExternal: Bool = false, afterComplete: @escaping (Bool) -> Void = { _ in }, analyticsContext: AnalyticsContext? = nil, progress: LoomSpinnerBinding? = nil) {
    let progress = progress ?? LoomSpinnerBinding.current
    func resolve(_ route: inAppLink) {
        resolveConfirmedLink(route, window: window, isExternal: isExternal, afterComplete: afterComplete, analyticsContext: analyticsContext, progress: progress)
    }
    if LockdownMode.effectiveRule(for: .links) != .allow {
        switch inapp {
        case .external, .nothing, .botCommand, .hashtag, .code, .tonsite:
            break
        case let .urlAuth(link, _):
            resolve(.external(link: link, true))
            return
        default:
            let link = inapp.link
            if isAddressedTelegramLink(link) {
                confirmLockdownCategory(for: window ?? mainWindow, category: .links, title: L.inApp.linksOpenLinkTitle, information: link, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: isExternal) { confirmed in
                    if confirmed { resolve(inapp) } else { afterComplete(false) }
                }
                return
            }
        }
    }
    resolve(inapp)
}

private enum ResolvedLinkPeerError {
    case doesntExists
    case privateAccess
    case generic
}

private func resolveLinkPeerSignal(username: String, context: AccountContext) -> Signal<Peer, ResolvedLinkPeerError> {
    if username.hasPrefix(privateTelegramPeerPrefix) {
        guard let peerSignal = privateChannel(username, context: context) else {
            return .fail(.doesntExists)
        }
        return peerSignal |> mapToSignalPromotingError { peer in
            if let peer { return .single(peer) }
            return .fail(.privateAccess)
        }
    }
    return namedPeer(username, context: context) |> mapToSignalPromotingError { peer in
        guard let peer else { return .fail(.doesntExists) }
        return .single(peer._asPeer())
    }
}

private func showResolvedLinkPeerError(_ error: ResolvedLinkPeerError, window: PlatformWindow) {
    switch error {
    case .doesntExists: LoomAppUI.toast(L.alert.userDoesntExists, for: window)
    case .privateAccess: LoomAppUI.toast(L.alert.privateChannelAccessError, for: window)
    case .generic: break
    }
}

private func executeExternalLink(_ link: String, needConfirm: Bool, window: PlatformWindow?, isExternal: Bool, analyticsContext: AnalyticsContext?, afterComplete: @escaping (Bool) -> Void) {
    if LockdownMode.effectiveRule(for: .links) == .never {
        LoomAppUI.toast(L.lockdown.blockedLinks, for: window ?? mainWindow)
        afterComplete(false)
        return
    }
    let origin = InAppLinkOrigin(analyticsContext)
    guard !link.isEmpty, let target = ExternalLinkTarget(link, isEmail: LoomText.isValidEmail) else { return }
    let url = target.url
    let lockdown = LockdownMode.effectiveRule(for: .links) == .ask
    var needConfirm = needConfirm || lockdown || url.host != target.unescapedHost

    var idnWarning: String?
    if let host = url.host, let asciiHost = target.idnASCIIHost {
        needConfirm = true
        if asciiHost != host {
            idnWarning = L.inAppLinks.idnWarning(host, asciiHost)
        }
    }
    if needConfirm, !lockdown, let host = target.unescapedHost, (appDelegate?.allowedDomains ?? []).contains(host) {
        needConfirm = false
        idnWarning = nil
    }
    if !lockdown, let withToken = appDelegate?.tryApplyAutologinToken(url.absoluteString), let autologinUrl = URL(string: withToken) {
        afterComplete(Platform.current.workspace.open(autologinUrl))
        return
    }

    let success: () -> Void = {
        guard LockdownMode.effectiveRule(for: .links) != .never else {
            LoomAppUI.toast(L.lockdown.blockedLinks, for: window ?? mainWindow)
            afterComplete(false)
            return
        }
        let delivery = analyticsContext?.beginPresentation()
        defer { delivery?.end() }
        afterComplete(Platform.current.workspace.open(target.openURL))
    }
    if needConfirm {
        var information = L.inAppLinks.confirmOpenExternalNew(target.displayURL)
        if let idnWarning { information += "\n\n" + idnWarning }
        if lockdown, let host = url.host { information = L.inAppLinks.destination(host) + information }
        confirmExternalLink(window: window ?? mainWindow, information: information, origin: origin, useLoomCaption: isExternal, success: success, cancel: { afterComplete(false) })
    } else {
        success()
    }
}

private func resolveConfirmedLink(_ inapp: inAppLink, window: PlatformWindow?, isExternal: Bool, afterComplete: @escaping (Bool) -> Void, analyticsContext: AnalyticsContext?, progress: LoomSpinnerBinding?) {
    let target = inapp.target
    let analyticsContext: AnalyticsContext? = target.analytics(inherited: analyticsContext)
    let presentation = analyticsContext?.beginPresentation()
    defer { presentation?.end() }

    func resolver(_ context: AccountContext) -> LinkResolver {
        LinkResolver(context: context, window: window ?? context.window, progress: progress, analyticsContext: analyticsContext)
    }

    if let linkKind = target.kind {
        Analytics.shared.send(AnalyticsEvents.linkOpen(linkKind: linkKind), scope: analyticsContext?.scope)
    }

    switch inapp {
    case let .action(_, context, perform): perform(resolver(context))
    case let .external(link, needConfirm):
        executeExternalLink(link, needConfirm: needConfirm, window: window, isExternal: isExternal, analyticsContext: analyticsContext, afterComplete: afterComplete)
        return
    case let .peerInfo(_, peerId, action, openChat, postId, callback):
        let messageId = postId.map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: MessageId.Id($0)) }
        callback(peerId, openChat, messageId, action)
    case let .comments(_, username, context, threadId, commentId):
        resolver(context).comments(username: username, threadId: threadId, commentId: commentId)
    case let .topic(_, username, context, threadId, commentId):
        resolver(context).topic(username: username, threadId: threadId, commentId: commentId)
    case let .followResolvedName(link, username, postId, forceProfile, context, action, callback):
        let referrer = affiliateReferrer(in: link, startPrefixes: context.appConfiguration.affiliateStartPrefixes)
        let origin = InAppLinkOrigin(analyticsContext).restricting(context: context, peerId: context.peerId)
        resolver(context).follow(username: username, referrer: referrer, postId: postId, forceProfile: forceProfile, action: action, origin: origin, callback: callback)
    case let .botInvite(_, username, context, callback):
        return resolver(context).botInvite(username: username, isExternal: isExternal, callback: callback, afterComplete: afterComplete)
    case let .inviteBotToGroup(_, username, context, action, rights, isChannel, callback):
        resolver(context).inviteBotToGroup(username: username, action: action, rights: rights, isChannel: isChannel, callback: callback)
    case let .botCommand(value, interaction), let .hashtag(value, interaction), let .callback(value, interaction), let .code(value, interaction): interaction(value)
    case let .joinchat(_, hash, context, interaction):
        resolver(context).invite(hash: hash, origin: InAppLinkOrigin(analyticsContext), interaction: interaction)
    case let .shareUrl(_, context, url, text):
        if !url.hasPrefix("@") {
            LoomScreens.present("share.modal", context: context, state: ["link": .string(url), "linkText": .string(text ?? "")], window: window ?? context.window)
        }
    case let .wallpaper(_, context, preview): resolver(context).wallpaper(preview)
    case let .stickerPack(_, reference, context, peerId):
        LoomScreens.present(stickerSetScreen(context: context, [reference], peerId: peerId), for: window ?? context.window)
    case let .socks(_, settings, _, applyProxy): applyProxy(settings)
    case .nothing, .instantView:
        break
    case let .passportUnavailable(_, context, cancellationURL):
        showPassportUnavailable(for: window ?? context?.window ?? mainWindow, cancellationURL: isExternal ? cancellationURL : nil)
        afterComplete(false)
        return
    case let .theme(_, context, name): resolver(context).previewTheme(name)
    case let .story(_, username, storyId, messageId, context):
        resolver(context).story(username, storyId: storyId, messageId: messageId)
    case let .unsupportedScheme(link, context, path):
        if path == "plugin" || path == "plugins" {
            afterComplete(TelegramLoomPlugins.link(link, context: context))
            return
        }
        if let page = InAppPage(path: path) {
            resolver(context).openPage(page)
            break
        }
        _ = resolver(context).pending(context.engine.resolve.getDeepLinkInfo(path: path)).start(next: { info in
            if let info { updateAppAsYouWish(text: info.message, updateApp: info.updateApp) }
        })
    case let .settings(_, context, section):
        return resolver(context).settings(section, afterComplete: afterComplete)
    case let .urlAuth(link, context): resolver(context).authorize(url: link, isOAuth: false)
    case let .folder(_, slug, context):
        LoomSpinnerBinding.during(progress) { loadAndShowSharedFolder(context: context, environment: context, slug: slug) }
    case let .loginCode(_, code): appDelegate?.applyExternalLoginCode(code)
    case let .boost(_, username, context): resolver(context).boost(username)
    case let .gift(_, slug, context): resolver(context).gift(slug)
    case let .tonsite(link, context):
        BrowserStateContext.get(context).open(tab: .tonsite(url: link), analyticsContext: analyticsContext, scope: .baseline)
    case let .nft(_, slug, context): resolver(context).nft(slug)
    case let .oauth(_, token, context):
        guard isExternal else { afterComplete(false); return }
        resolver(context).authorize(url: "tg://oauth?token=\(token)", isOAuth: true)
    }
    afterComplete(true)
}

extension LinkResolver {
    func present(_ controller: LoomPresentable?) {
        LoomScreens.present(controller, for: window)
    }
}

private extension LinkResolver {
    func openPage(_ page: InAppPage) {
        switch page {
        case .chats: context.bindings.mainViewController?.showChatList()
        case .search: context.bindings.mainViewController?.focusSearch(animated: true)
        case .contacts: context.bindings.mainViewController?.showContacts()
        case .addContact: LoomScreens.open("contacts.add", context: context, presentation: .modal)
        case .newGroup: context.composeCreateGroup()
        case .newChannel: context.composeCreateChannel()
        }
    }

    func follow(username: String, referrer: String?, postId: Int32?, forceProfile: Bool, action: ChatInitialAction?, origin: InAppLinkOrigin, callback: @escaping LinkPeerCallback) {
        let isPrivate = username.hasPrefix(privateTelegramPeerPrefix)
        let lookup: Signal<Peer?, NoError>
        if isPrivate {
            guard let channel = privateChannel(username, context: context) else {
                LoomAppUI.toast(L.alert.privateChannelAccessError, for: window)
                return
            }
            lookup = channel
        } else {
            lookup = resolveUsernameOrPhoneSignal(username: username, referrer: referrer, context: context) |> mapToSignal { peer -> Signal<Peer?, NoError> in
                guard peer == nil, referrer != nil else { return .single(peer?._asPeer()) }
                return resolveUsernameOrPhoneSignal(username: username, referrer: nil, context: context) |> map { $0?._asPeer() }
            }
        }
        _ = origin.preserving(pending(lookup |> take(1))).start(next: { peer in
            if isPrivate, peer == nil || (peer as? TelegramChannel)?.participationStatus == .kicked {
                LoomAppUI.toast(L.alert.privateChannelAccessError, for: window)
                return
            }
            guard let peer else { LoomAppUI.info(L.alert.userDoesntExists, for: window); return }
            let message = postId.map { MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: $0) }
            let open: (Peer, MessageId?, ChatInitialAction?) -> Void = {
                openPeer($0, messageId: $1, action: $2, forceProfile: forceProfile, origin: origin, callback: callback)
            }
            guard !isPrivate, peer.isBot, let action else { return open(peer, message, action) }
            switch action {
            case let .attachBot(name, _, choose):
                attachBot(peer, botname: name, choose: choose, action: action, messageId: message, origin: origin, callback: callback)
            case let .makeWebview(name, command):
                webApp(peer, appname: name, command: command, messageId: message, origin: origin, callback: open)
            default: open(peer, message, action)
            }
        })
    }

    func openPeer(_ peer: Peer, messageId: MessageId?, action: ChatInitialAction?, forceProfile: Bool, origin inheritedOrigin: InAppLinkOrigin, callback: @escaping LinkPeerCallback) {
        let origin = inheritedOrigin.restricting(context: context, peerId: peer.id)
        origin.perform {
            guard peerIsChannelForum(peer) else {
                let hasText = if case .inputText = action { true } else { false }
                var id = peer.id
                if case .direct = action { id = (peer as? TelegramChannel)?.linkedMonoforumId ?? id }
                origin.restricting(context: context, peerId: id).perform {
                    callback(id, !forceProfile && (peer.isChannel || peer.isSupergroup || peer.isBot || hasText), messageId, forceProfile ? nil : action)
                }
                return
            }
            let current = ChatController.binding(context.bindings.rootNavigation().controller)
            let voice: ChatInitialAction? = if case .joinVoiceChat = action { action } else { nil }
            if messageId == nil, let voice, let current, current.chatLocation.peerId == peer.id, current.mode == .history || current.mode.isTopicMode {
                LoomModals.closeAll(in: window)
                context.window.makeKeyAndOrderFront(nil)
                current.chatInteraction.invokeInitialAction(action: voice)
                return
            }
            LoomModals.closeAll(in: window)
            guard let messageId else {
                let reusing = current?.chatLocation == ChatLocation.peer(peer.id)
                ForumUI.open(peer.id, addition: true, context: context, initialAction: reusing ? nil : voice, analyticsContext: origin.context)
                return
            }
            _ = origin.preserving(pending(context.engine.messages.loadChatMessage(messageId))).start(next: { message in
                guard let thread = message?.threadId else { return }
                let focus = thread == Int64(messageId.id) ? nil : messageId
                let ready = ForumUI.openTopic(thread, peerId: peer.id, context: context, messageId: focus, animated: true, addition: true, analyticsContext: origin.context)
                _ = origin.preserving(ready |> take(1)).start(next: { opened in
                    if !opened { ForumUI.open(peer.id, addition: true, context: context, analyticsContext: origin.context) }
                })
            })
        }
    }

    func comments(username: String, threadId: Int32, commentId: Int32?) {
        let origin = InAppLinkOrigin(analyticsContext).restricting(context: context, peerId: context.peerId)
        let firstPeer: Signal<Peer, ResolvedLinkPeerError> = origin.preserving(resolveLinkPeerSignal(username: username, context: context) |> take(1))
        let threadSignal: Signal<(ThreadInfo, Peer), ResolvedLinkPeerError> = firstPeer |> mapToSignal { peer in
            let messageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: threadId)
            let infoSignal: Signal<ThreadInfo, FetchChannelReplyThreadMessageError> = fetchAndPreloadReplyThreadInfo(context: context, subject: peer.isChannel ? .channelPost(messageId) : .groupMessage(messageId))
            return (infoSignal |> map { ($0, peer) }) |> mapError { _ in .generic }
        }
        _ = origin.preserving(pending((threadSignal |> deliverOnMainQueue) |> take(1))).start(next: { result, peer in
            openComments(result, peer: peer, threadId: threadId, commentId: commentId, origin: origin)
        }, error: { showResolvedLinkPeerError($0, window: window) })
    }

    func openComments(_ result: ThreadInfo, peer: Peer, threadId: Int32, commentId: Int32?, origin inheritedOrigin: InAppLinkOrigin) {
        let origin = inheritedOrigin.restricting(context: context, peerId: peer.id).restricting(context: context, peerId: result.message.peerId)
        origin.perform {
            let threadMessageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: threadId)
            let navigation = context.bindings.rootNavigation()
            let current = ChatController.binding(navigation.controller)
            let commentMessageId = commentId.map { MessageId(peerId: result.message.peerId, namespace: Namespaces.Message.Cloud, id: $0) }
            if let current, current.chatLocation.peerId == result.message.peerId, current.chatLocation.threadId == result.message.threadId {
                if let analyticsContext = origin.context { current.inheritAnalyticsContext(analyticsContext) }
                if let commentMessageId {
                    current.chatInteraction.focusMessageId(nil, .init(messageId: commentMessageId, string: nil), .CenterEmpty)
                }
            } else {
                let mode: ReplyThreadMode = peer.isChannel ? .comments(origin: threadMessageId)
                    : peerIsChannelForum(peer) ? .topic(origin: threadMessageId) : .replies(origin: threadMessageId)
                let controller = LoomScreens.controller("chat.screen", context: context, native: ["location": ChatLocation.thread(result.message), "mode": ChatMode.thread(mode: mode), "focus": ChatFocusTarget(messageId: commentMessageId) as Any, "holder": result.contextHolder as Any]) as! LoomScreenController
                if let analyticsContext = origin.context { ChatController.binding(controller)?.inheritAnalyticsContext(analyticsContext) }
                navigation.push(controller)
            }
        }
    }

    func topic(username: String, threadId: Int32, commentId: Int32?) {
        let origin = InAppLinkOrigin(analyticsContext).restricting(context: context, peerId: context.peerId)
        let deliveredPeer: Signal<Peer, ResolvedLinkPeerError> = (resolveLinkPeerSignal(username: username, context: context) |> take(1)) |> deliverOnMainQueue
        _ = origin.preserving(pending(deliveredPeer)).start(next: { peer in
            openTopic(peer, threadId: threadId, commentId: commentId, origin: origin)
        }, error: { showResolvedLinkPeerError($0, window: window) })
    }

    func openTopic(_ peer: Peer, threadId: Int32, commentId: Int32?, origin inheritedOrigin: InAppLinkOrigin) {
        let origin = inheritedOrigin.restricting(context: context, peerId: peer.id)
        origin.perform {
            let messageId = commentId.map { MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: $0) }
            let ready = ForumUI.openTopic(Int64(threadId), peerId: peer.id, context: context, messageId: messageId, animated: true, addition: true, analyticsContext: origin.context)
            _ = origin.preserving(ready |> take(1)).start()
        }
    }

    func story(_ username: String, storyId: Int32, messageId: MessageId?) {
        let origin = InAppLinkOrigin(analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(context: context, peerId: messageId?.peerId ?? context.peerId)
        let signal = pending(namedPeer(username, context: context) |> map { $0?._asPeer() })
        _ = origin.preserving(signal).start(next: { peer in
            guard let peer else { LoomAppUI.toast(L.alert.userDoesntExists, for: window); return }
            let controller = ChatController.binding(context.bindings.rootNavigation().controller)
            if let messageId, controller?.chatLocation.peerId == messageId.peerId {
                controller?.chatInteraction.openStoryObserved(messageId, .init(peerId: peer.id, id: storyId), analyticsContext: origin.context ?? Analytics.shared.unresolvedContext())
            } else {
                StoryModalController.ShowSingleStory(context: context, storyId: .init(peerId: peer.id, id: storyId), initialId: nil, emptyCallback: {
                    LoomAppUI.toast(L.story.errorNotExist, for: window)
                }, analyticsContext: origin.context, waiting: ambientInlineWait(window))
            }
        })
    }

    func businessLink(_ slug: String) {
        _ = pending(context.engine.peers.resolveMessageLink(slug: slug)).startStandalone(next: { link in
            guard let link else { LoomAppUI.toast(L.chatLink.unavailable, for: window); return }
            let navigation = context.bindings.rootNavigation()
            let textState = ChatTextInputState(inputText: link.message, selectionRange: link.message.length ..< link.message.length, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: link.entities), associatedMedia: [:]))
            let action: ChatInitialAction = .inputText(text: textState, behavior: .automatic)
            if let current = ChatController.binding(navigation.controller) {
                if current.chatLocation.peerId == link.peer.id {
                    current.chatInteraction.invokeInitialAction(action: action)
                } else {
                    current.chatInteraction.openInfo(link.peer.id, true, nil, action)
                }
            } else {
                openChatWithLockdown(context, peerId: link.peer.id, navigation: navigation, initialAction: action)
            }
        })
    }

    func boost(_ username: String) {
        let signal: Signal<(Peer, ChannelBoostStatus?, MyBoostStatus?)?, NoError> = resolveUsername(username: username, context: context) |> mapToSignal { value in
            guard let value else { return .single(nil) }
            return combineLatest(context.engine.peers.getChannelBoostStatus(peerId: value.id), context.engine.peers.getMyBoostStatus()) |> map { (value, $0, $1) }
        }
        _ = pending(signal).start(next: { value in
            if let value, let boosts = value.1 {
                present(LoomScreens.modal("boosts.overview", context: context, native: ["peer": value.0, "boosts": boosts, "myStatus": value.2 as Any]))
            } else if value == nil {
                LoomAppUI.info(username.contains(privateTelegramPeerPrefix) ? L.channel.boostPrivateError : L.alert.userDoesntExists, for: window)
            } else {
                LoomAppUI.info(L.unscoped.unknownError, for: window)
            }
        })
    }
}

private extension LinkResolver {
    func invite(hash: String, origin inheritedOrigin: InAppLinkOrigin, interaction: @escaping LinkPeerCallback) {
        let origin = InAppLinkOrigin(inheritedOrigin.context ?? Analytics.shared.unresolvedContext()).restricting(context: context, peerId: context.peerId)
        let openPeer: (Peer, ChatInitialAction?) -> Void = { peer, action in
            let destination = origin.restricting(context: context, peerId: peer.id)
            destination.perform {
                if peerIsChannelForum(peer) {
                    ForumUI.open(peer.id, addition: true, context: context, analyticsContext: destination.context)
                } else {
                    interaction(peer.id, true, nil, action)
                }
            }
        }
        origin.perform {
            let signal = context.engine.peers.joinLinkInformation(hash) |> take(1) |> deliverOnMainQueue
            _ = origin.preserving(pending(signal)).start(next: { result in
                switch result {
                case let .alreadyJoined(peer):
                    openPeer(peer._asPeer(), nil)
                case let .invite(state):
                    if state.flags.canRefulfillSubscription {
                        let signal = context.engine.peers.joinChatInteractively(with: hash) |> take(1) |> deliverOnMainQueue
                        _ = origin.preserving(pending(signal)).start(next: { outcome in
                            switch outcome {
                            case let .joined(peer):
                                if let peer { openPeer(peer._asPeer(), nil) }
                            case let .webView(webView):
                                openJoinChatBotWebView(context: context, botId: webView.botPeer.id, url: webView.url, queryId: webView.queryId, joinedPeerId: webView.peerId, analyticsContext: origin.context)
                            }
                        }, error: { error in
                            switch error {
                            case .tooMuchJoined:
                                FeatureNavigationAppActions.showInactiveChannelsObserved(context, .join, analyticsContext: origin.context ?? Analytics.shared.unresolvedContext())
                            case .requestSent: LoomAppUI.toast(L.requestJoin.sent, for: window)
                            case .tooMuchUsers: LoomAppUI.toast(L.group.usersTooMuchError, for: window)
                            case .flood: LoomAppUI.toast(L.joinLink.floodError, for: window)
                            case .generic: LoomAppUI.toast(L.unscoped.unknownError, for: window)
                            }
                        })
                    } else if state.subscriptionPricing != nil {
                        let paid = Atomic(value: false)
                        present(LoomScreens.modal("stars.purchase", context: context, native: ["source": BotPaymentInvoiceSource.starsChatSubscription(hash: hash), "type": StarPurchaseType.subscription(state), "analyticsContext": origin.context, "completion": { (status: StarPurchaseCompletionStatus) in
                            origin.perform {
                                guard case let .paid(_, peerId) = status, !paid.swap(true) else { return }
                                guard let peerId else { return }
                                let destination = origin.restricting(context: context, peerId: peerId)
                                delay(1.0, closure: {
                                    destination.perform { interaction(peerId, true, nil, nil) }
                                })
                            }
                        }]))
                    } else {
                        var native = InviteJoinScreens.native(state)
                        native["analyticsContext"] = origin.context
                        _ = LoomScreens.present(state.flags.requestNeeded ? "invite.requestJoin" : "invite.joinPreview", context: context, state: InviteJoinScreens.state(state).merging(["hash": .string(hash)]) { $1 }, native: native, window: window, onResult: { result in
                            guard case let .record(fields) = result else { return }
                            let peerId: (String) -> PeerId? = { fields[$0]?.asString.flatMap(Int64.init).map(PeerId.init) }
                            switch fields["status"]?.asString {
                            case "joined":
                                guard let id = peerId("peer") else { return }
                                _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> deliverOnMainQueue).start(next: { peer in
                                    if let peer { openPeer(peer._asPeer(), nil) }
                                })
                            case "webView":
                                guard case let .record(webView)? = fields["webView"], let bot = webView["bot"]?.asString.flatMap(Int64.init), let queryId = webView["queryId"]?.asString.flatMap(Int64.init) else { return }
                                openJoinChatBotWebView(context: context, botId: PeerId(bot), url: webView["url"]?.asString, queryId: queryId, joinedPeerId: webView["peer"]?.asString.flatMap(Int64.init).map(PeerId.init), analyticsContext: origin.context)
                            case "tooMuchJoined":
                                FeatureNavigationAppActions.showInactiveChannelsObserved(context, .join, analyticsContext: origin.context ?? Analytics.shared.unresolvedContext())
                            default:
                                break
                            }
                        })
                    }
                case let .peek(peer, peek):
                    openPeer(peer._asPeer(), .closeAfter(peek))
                case .invalidHash: LoomAppUI.toast(L.link.expired, for: window)
                }
            }, error: { error in
                switch error {
                case .generic: LoomAppUI.toast(L.unscoped.unknownError, for: window)
                case .flood: LoomAppUI.toast(L.joinLink.floodError, for: window)
                }
            })
        }
    }

    func joinCall(_ slug: String) {
        let morphSource = LoomModalMorphContext.current
        let morphSnapshot = LoomModalMorphContext.consumeSnapshot()
        _ = pending(context.engine.calls.getCurrentGroupCall(reference: .link(slug: slug))).start(next: { summary in
            if let summary, let controller = conferencePreview(context: context, summary: summary, slug: slug) {
                _ = LoomModalMorphContext.withSource(morphSource ?? LoomModalMorphContext.current) {
                    LoomScreens.present(controller, for: window, source: morphSnapshot.map(LoomModalSource.snapshot) ?? .automatic)
                }
            }
        }, error: { _ in
            LoomAppUI.toast(L.groupCall.inviteLinkExpired, for: window)
        })
    }
}

private extension LinkResolver {
    func invoice(slug: String, origin inheritedOrigin: InAppLinkOrigin) {
        let origin = InAppLinkOrigin(inheritedOrigin.context ?? Analytics.shared.unresolvedContext()).restricting(context: context, peerId: context.peerId)
        origin.perform {
            let signal = pending(context.engine.payments.fetchBotPaymentInvoice(source: .slug(slug)) |> take(1))
            _ = origin.preserving(signal).start(next: { invoice in
                if invoice.currency == XTR {
                    present(LoomScreens.modal("stars.purchase", context: context, native: ["invoice": invoice, "source": BotPaymentInvoiceSource.slug(slug), "type": invoice.subscriptionPeriod != nil ? StarPurchaseType.botSubscription(invoice) : StarPurchaseType.bot, "analyticsContext": origin.context]))
                } else {
                    present(LoomScreens.modal("payments.checkout", context: context, state: ["slug": .string(slug)], native: ["invoice": invoice, "analyticsContext": origin.context ?? Analytics.shared.unresolvedContext()]))
                }
            }, error: { error in
                let text: String
                switch error {
                case .alreadyActive: text = L.payments.invoiceAlreadyActive
                case .generic: text = L.payments.invoiceNotExists
                case .noPaymentNeeded, .starGiftResellTooEarly: text = L.unscoped.unknownError
                case .disallowedStarGift: text = L.gift.sendDisallowError
                case .starGiftUserLimit: text = L.gift.optionsGiftBuyLimitReached
                }
                LoomAppUI.toast(text, for: window)
            })
        }
    }

    func premiumOffer(_ ref: String?) {
        if !context.premiumIsBlocked {
            if context.isPremium {
                LoomAppUI.toast(L.premium.offsetAlreadyHave, for: window)
            } else if let modal = findPremiumBoarding(in: window) {
                _ = modal.screen.handle("buy")
            } else {
                prem(with: LoomScreens.controller("premium.boarding", context: context, native: ["source": PremiumLogEventsSource.deeplink(ref)]), for: window)
            }
        }
    }

    func starsTopup(_ amount: Int64, purpose: String) {
        let balance: Signal<StarsAmount?, NoError> = (((context.starsContext.state |> map { $0?.balance }) |> take(1)) |> deliverOnMainQueue)
        _ = balance.startStandalone(next: { balance in
            guard let balance else { return }
            if balance.value >= amount {
                LoomAppUI.toast(L.stars.youHaveEnough, for: window, callback: { _ in
                    present(LoomScreens.modal("stars.list", context: context, native: ["source": Star_ListScreenSource.buy(suffix: purpose, amount: nil)]))
                })
            } else if let controller = LoomScreens.modal("stars.list", context: context, native: ["source": Star_ListScreenSource.buy(suffix: purpose, amount: amount)]) {
                LoomScreens.present(controller, for: window)
            }
        })
    }

    func gift(_ slug: String) {
        _ = pending(context.engine.payments.checkPremiumGiftCode(slug: slug)).start(next: { info in
            if let info, let controller = LoomScreens.modal("boost.giftlink", context: context, state: ["code": LoomAppDataAccountBackend.giftCodeRecord(info)]) {
                LoomScreens.present(controller, for: window)
            } else {
                LoomAppUI.info(L.unscoped.unknownError, for: window)
            }
        })
    }

    func chooseGiftRecipients() {
        _ = LoomPeerPicker.present(window: window, context: context, title: L.premium.giftTitle, source: .contacts(settings: [.contacts, .remote, .excludeBots]), limit: 10).start(next: { peerIds in
            LoomScreens.open("premium.gifting", context: context, native: ["order": PremiumGiftOrder(context: context, recipients: peerIds)], window: window)
        })
    }

    func nft(_ slug: String) {
        _ = pending(context.engine.payments.getUniqueStarGift(slug: slug)).start(next: { gift in
            present(LoomScreens.modal("stars.gift.nft", context: context, native: ["gift": StarGift.unique(gift), "source": StarGiftNftSource.quickLook(nil, gift)]))
        }, error: { error in
            LoomAppUI.toast(error == .alreadyBurned ? L.chatService.giftUsedForCrafting : L.unscoped.unknownError, for: window)
        })
    }

    func auction(slug: String) {
        let signal = context.giftAuctionsManager.auctionContext(for: .slug(slug)) |> deliverOnMainQueue
        _ = pending(signal).startStandalone(next: { auctionContext in
            guard let auctionContext else {
                LoomAppUI.toast(L.auction.errorNotExists, for: window)
                return
            }
            if auctionContext.isActive {
                LoomScreens.open("stars.auctionbid", context: context, native: ["request": GiftBidRequest(context: context, auction: auctionContext, peerId: context.peerId) as Any], window: window)
                return
            }
            openGiftAuctionPreview(auctionContext.gift, context: context, window: window) { result in
                guard result == "join" else { return }
                if auctionContext.gift.generic?.upgradeVariantsCount != nil {
                    _ = pending(context.engine.payments.getStarGiftUpgradeAttributes(giftId: auctionContext.gift.giftId)).startStandalone(next: { attributes in
                        if let attributes, let modal = giftSelfAuction(auctionContext.gift, attributes, context: context) { LoomScreens.present(modal, for: window) }
                    })
                } else if let gift = auctionContext.gift.generic, let peer = context.myPeer {
                    LoomScreens.present("stars.gift.preview", context: context, native: ["gift": gift, "peer": EnginePeer(peer)], window: window)
                }
            }
        })
    }

    @available(macOS 10.15, *)
    func sendGrams(_ data: ParsedSendGramsLink, walletContext: WalletContext) {
        switch data {
        case .invalid: LoomAppUI.toast(L.inAppLinks.invalidWalletLink, for: window)
        case .wallet, .staking:
            WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: context.walletContext, for: window, opensStaking: data == .staking)
        case let .send(recipient, amount):
            switch walletContext.stateValue.phase {
            case .empty, .creating, .failed:
                WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: context.walletContext, for: window)
            case .restoring, .wallet:
                switch recipient {
                case let .address(address):
                    LoomScreens.present(WalletLoomScreens.transferScreen(address), context: context, state: ["initialAddress": .string(address), "initialAmount": amount.map { .int(Int($0)) } ?? .null], native: ["wallet": walletContext], window: window)
                case let .username(username):
                    _ = pending(namedPeer(username, context: context) |> take(1)).start(next: { peer in
                        let user = peer?._asPeer() as? TelegramUser
                        guard let user else {
                            LoomAppUI.toast(L.alert.userDoesntExists, for: window)
                            return
                        }
                        let completed = {
                            LoomModals.closeAll(in: window)
                            openChatWithLockdown(context, peerId: user.id)
                        }
                        LoomScreens.present("wallet.send", context: context, state: ["initialAmount": amount.map { .int(Int($0)) } ?? .null], native: ["wallet": walletContext, "peer": user, "completed": completed], window: window)
                    })
                }
            }
        }
    }
}

private extension LinkResolver {
    func wallpaper(_ preview: ParsedWallpaperLink) {
        let present: (TelegramWallpaper, WallpaperSettings?) -> Void = { wallpaper, settings in
            let display = settings.map { Wallpaper(wallpaper).withUpdatedSettings($0) } ?? Wallpaper(wallpaper)
            LoomScreens.present("wallpaper.preview", context: context, native: ["wallpaper": display, "source": WallpaperSource.link(wallpaper)])
        }
        switch preview {
        case let .gradient(id, colors, settings):
            present(.gradient(.init(id: id, colors: colors, settings: settings)), nil)
        case let .slug(slug, settings):
            _ = linkProgress(getWallpaper(network: context.account.network, slug: slug) |> deliverOnMainQueue, progress: progress, window: context.window).start(next: { wallpaper in
                present(wallpaper, settings)
            }, error: { _ in
                LoomAppUI.toast(L.wallpaperPreview.doesntExists, for: window)
            })
        }
    }

    func previewTheme(_ name: String) {
        _ = pending(getTheme(account: context.account, slug: name)).start(next: { value in
            if value.file == nil && value.settings == nil {
                LoomScreens.open("appearance.edittheme", context: context, native: ["theme": value, "initial": theme])
            } else {
                LoomScreens.present("settings.themepreview", context: context, native: ["theme": value], window: window)
            }
        }, error: { _ in
            LoomAppUI.info(L.theme.getThemeError, for: window)
        })
    }

    func applyLocalization(_ value: String) {
        _ = pending(context.engine.localization.requestLocalizationPreview(identifier: value) |> deliverOnMainQueue).start(next: { info in
            if appAppearance.language.primaryLanguage.languageCode == info.languageCode {
                LoomAppUI.info(L.applyLanguage.changeLanguageAlreadyActive(info.title), for: window)
            } else if info.totalStringCount == 0 {
                LoomAppUI.ask(L.applyLanguage.unsufficientDataText(info.title), title: L.applyLanguage.unsufficientDataTitle, third: L.applyLanguage.unsufficientDataOpenPlatform, for: window) { answer in
                    if answer.third { execute(inapp: inAppLink.external(link: info.platformUrl, false)) }
                }
            } else {
                LoomScreens.present("settings.languagepreview", context: context, state: [
                    "code": .string(info.languageCode), "name": .string(info.title), "official": .bool(info.isOfficial), "platformUrl": .string(info.platformUrl),
                    "totalStringCount": .int(Int(info.totalStringCount)), "translatedStringCount": .int(Int(info.translatedStringCount)),
                ], window: window)
            }
        }, error: { _ in
            LoomAppUI.info(L.localization.previewErrorGeneric, for: window)
        })
    }

    func addStyle(_ slug: String) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let signal = fetchAiStylePreviewInfo(context: context, slug: slug, analyticsContext: origin) |> deliverOnMainQueue
        _ = origin.preservingPresentation(pending(signal)).start(next: { info in
            if let info {
                LoomScreens.open("translate.ai_style_preview", context: context, state: info, native: ["analyticsContext": origin], window: window)
            } else {
                LoomAppUI.toast(L.inAppLinks.styleNotFound, for: window)
            }
        })
    }

    func confirmPhone(_ phone: String, hash: String) {
        _ = linkProgress(context.engine.auth.requestCancelAccountResetData(hash: hash) |> deliverOnMainQueue, progress: progress, window: context.window).start(next: { data in
            LoomScreens.open("settings.cancelreset", context: context, state: ["phone": .string(phone), "hash": .string(data.hash), "info": LoomAppDataAccountBackend.resetCodeRecord(data, now: Date().timeIntervalSince1970)], presentation: .modal)
        }, error: { error in
            LoomAppUI.info(error == .limitExceeded ? L.login.floodWait : L.unscoped.unknownError, for: window)
        })
    }

    func authorize(url: String, isOAuth: Bool) {
        let subject: MessageActionUrlSubject = .url(url: url, inAppOrigin: nil)
        _ = pending(context.engine.messages.requestMessageActionUrlAuth(subject: subject)).start(next: { result in
            switch result {
            case let .accepted(acceptedUrl):
                if let acceptedUrl {
                    execute(inapp: .external(link: acceptedUrl, false))
                } else if isOAuth {
                    LoomAppUI.toast(L.inAppLinks.loginSuccess, for: window)
                }
            case .default:
                if isOAuth {
                    LoomAppUI.toast(L.inAppLinks.authFailed, for: window)
                } else {
                    execute(inapp: .external(link: url, true))
                }
            case let .request(domain, bot, clientData, flags, matchCodes, userIdHint):
                let data = LoginWidgetData(domain: domain, bot: EnginePeer(bot), clientData: clientData, flags: flags, subject: subject, matchCodes: matchCodes, userIdHint: userIdHint)
                showLoginWidgetConfirmation(context: context, data: data)
            }
        })
    }
}

private func updateAppAsYouWish(text: String, updateApp: Bool) {
    if updateApp {
        LoomAppUI.ask(text, ok: L.alert.buttonOKUpdateApp, cancel: L.modal.cancel, for: mainWindow) { answer in
            guard answer.ok else { return }
            #if APP_STORE
            execute(inapp: inAppLink.external(link: itunesAppLink, false))
            #else
            (Platform.current.application.delegate as? AppDelegate)?.checkForUpdates(updateApp)
            #endif
        }
    } else {
        LoomAppUI.info(text, ok: L.modal.ok, for: mainWindow)
    }
}

enum inAppLink {
    case action(String, AccountContext, (LinkResolver) -> Void)
    case external(link:String, Bool)
    case tonsite(link: String, context: AccountContext)
    case peerInfo(link: String, peerId:PeerId, action:ChatInitialAction?, openChat:Bool, postId:Int32?, callback: LinkPeerCallback)
    case followResolvedName(link: String, username:String, postId:Int32?, forceProfile: Bool, context: AccountContext, action:ChatInitialAction?, callback: LinkPeerCallback)
    case comments(link: String, username:String, context: AccountContext, threadId: Int32, commentId: Int32?)
    case topic(link: String, username:String, context: AccountContext, threadId: Int32, commentId: Int32?)
    case botInvite(link: String, username: String, context: AccountContext, callback: LinkPeerCallback)
    case inviteBotToGroup(link: String, username:String, context: AccountContext, action:ChatInitialAction?, rights: String?, isChannel: Bool, callback: LinkPeerCallback)
    case botCommand(String, (String)->Void)
    case callback(String, (String)->Void)
    case code(String, (String)->Void)
    case hashtag(String, (String)->Void)
    case shareUrl(link: String, AccountContext, String, String?)
    case joinchat(link: String, String, context: AccountContext, callback: LinkPeerCallback)
    case stickerPack(link: String, StickerPackPreviewSource, context: AccountContext, peerId:PeerId?)
    case nothing
    case socks(link: String, ProxyServerSettings, context: AccountContext, applyProxy:(ProxyServerSettings)->Void)
    case passportUnavailable(link: String, context: AccountContext?, cancellationURL: String?)
    case unsupportedScheme(link: String, context: AccountContext, path: String)
    case wallpaper(link: String, context: AccountContext, preview: ParsedWallpaperLink)
    case theme(link: String, context: AccountContext, name: String)
    case instantView(link: String, webpage: TelegramMediaWebpage, anchor: String?)
    case settings(link: String, context: AccountContext, section: InAppSettingsSection)
    case urlAuth(link: String, context: AccountContext)
    case loginCode(link: String, code: String)
    case folder(link: String, slug: String, context: AccountContext)
    case story(link: String, username: String, storyId: Int32, messageId: MessageId?, context: AccountContext)
    case boost(link: String, username: String, context: AccountContext)
    case gift(link: String, slug: String, context: AccountContext)
    case nft(link: String, slug: String, context: AccountContext)
    case oauth(link: String, token: String, context: AccountContext)

    var link: String { target.url }

    fileprivate var target: LinkTarget {
        switch self {
        case let .external(url, _):
            return LinkTarget(url.hasPrefix("mailto:") ? url.replacingOccurrences(of: "mailto:", with: "") : url, kind: .external)
        case let .peerInfo(url, peer, _, _, _, _):
            return LinkTarget(url, peer: peer, kind: .peer)
        case let .followResolvedName(url, _, post, _, context, action, _):
            switch action {
            case .makeWebview, .openWebview: return LinkTarget(url, context, kind: .miniApp)
            default: return LinkTarget(url, context, kind: post == nil ? .peer : .message)
            }
        case let .inviteBotToGroup(url, _, context, _, _, _, _): return LinkTarget(url, context, kind: .peer)
        case let .stickerPack(url, _, context, peer): return LinkTarget(url, context, peer: peer, kind: .stickers)
        case let .story(url, _, _, message, context): return LinkTarget(url, context, peer: message?.peerId)
        case let .comments(url, _, context, _, _), let .topic(url, _, context, _, _): return LinkTarget(url, context, kind: .message)
        case let .joinchat(url, _, context, _), let .botInvite(url, _, context, _): return LinkTarget(url, context, kind: .invite)
        case let .theme(url, context, _): return LinkTarget(url, context, kind: .theme)
        case let .socks(url, _, context, _): return LinkTarget(url, context, kind: .proxy)
        case let .urlAuth(url, context), let .oauth(url, _, context): return LinkTarget(url, context, kind: nil)
        case let .botCommand(url, _), let .callback(url, _), let .code(url, _), let .hashtag(url, _): return LinkTarget(url, kind: nil)
        case let .instantView(url, _, _), let .loginCode(url, _): return LinkTarget(url)
        case .nothing: return LinkTarget("")
        case let .passportUnavailable(url, context, _): return LinkTarget(url, context)
        case let .action(url, context, _), let .tonsite(url, context), let .shareUrl(url, context, _, _),
             let .unsupportedScheme(url, context, _), let .wallpaper(url, context, _), let .settings(url, context, _),
             let .folder(url, _, context), let .boost(url, _, context), let .gift(url, _, context), let .nft(url, _, context):
            return LinkTarget(url, context)
        }
    }
}

private struct LinkTarget {
    let url: String
    let context: AccountContext?
    let peer: PeerId?
    let kind: AnalyticsEvents.LinkOpenLinkKind?

    init(_ url: String, _ context: AccountContext? = nil, peer: PeerId? = nil, kind: AnalyticsEvents.LinkOpenLinkKind? = .other) {
        self.url = url
        self.context = context
        self.peer = peer
        self.kind = url.isEmpty ? nil : kind
    }

    func analytics(inherited: AnalyticsContext?) -> AnalyticsContext {
        let origin = inherited ?? Analytics.shared.unresolvedContext()
        guard let context else { return peer.map { origin.restricting(peerId: $0) } ?? origin }
        return Analytics.shared.captureContext(engine: context.engine, peerId: peer ?? context.peerId, inherited: origin)
    }
}

@available(macOS 10.15, *)
private func withAvailableWallet(context: AccountContext, _ action: @escaping (AccountContext, WalletContext) -> Void) {
    context.withWalletAvailability { [weak context] available in
        guard let context else { return }
        guard available else {
            LoomAppUI.toast(L.inAppLinks.walletUnavailable, for: context.window)
            return
        }
        guard let walletContext = context.walletContext else { return }
        action(context, walletContext)
    }
}

func inApp(for url:NSString, context: AccountContext? = nil, peerId:PeerId? = nil, messageId: MessageId? = nil, openInfo: LinkPeerCallback? = nil, hashtag:((String)->Void)? = nil, command:((String)->Void)? = nil, applyProxy:((ProxyServerSettings) -> Void)? = nil, confirm: Bool = false) -> inAppLink {
    if let route = passportUnavailableRoute(url as String) {
        return .passportUnavailable(link: route.link, context: context, cancellationURL: route.cancellationURL)
    }

    let source = normalizedTelegramLinkQuery(url as String)
    if #available(macOS 10.15, *), let context, context.walletContext != nil, WalletContext.isTonConnectUrl(source) {
        return .callback(source, { link in
            withAvailableWallet(context: context) { context, walletContext in
                WalletUI.walletEnsureSigningAccess(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, window: context.window) {
                    walletContext.processTonConnectUrl(link)
                }
            }
        })
    }

    let options = InAppLinkParsingOptions(
        peerId: peerId,
        messageId: messageId,
        urlAuthDomains: context.map { urlAuthDomains(for: $0.appConfiguration) } ?? [],
        hasContext: context != nil,
        hasOpenInfo: openInfo != nil,
        hasHashtag: hashtag != nil,
        hasCommand: command != nil,
        hasApplyProxy: applyProxy != nil,
        confirm: confirm
    )
    let parsed = parseInAppLink(url, options: options)
    switch parsed {
    case let .external(link, confirm): return .external(link: link, confirm)
    case .nothing: return .nothing
    case let .botCommand(value): return command.map { .botCommand(value, $0) } ?? .nothing
    case let .hashtag(value): return hashtag.map { .hashtag(value, $0) } ?? .nothing
    case let .loginCode(link, code): return .loginCode(link: link, code: code)
    case let .requestSecureId(link, value): return .passportUnavailable(link: link, context: context, cancellationURL: value.cancellationURL)
    default: break
    }

    guard let context else { return .nothing }
    switch parsed {
    case let .tonsite(link): return .tonsite(link: link, context: context)
    case let .followResolvedName(link, username, postId, forceProfile, action): return openInfo.map { .followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action.map(chatInitialAction), callback: $0) } ?? .nothing
    case let .contactToken(link, token, freeToken):
        guard let openInfo else { return .nothing }
        return .action(link, context) { $0.contact($0.context.engine.peers.importContactToken(token: token), freeToken: freeToken, callback: openInfo) }
    case let .noPaidMessagesToken(link, username, token):
        guard let openInfo else { return .nothing }
        return .action(link, context) { $0.contact(resolveUsernameOrPhoneSignal(username: username, referrer: nil, context: $0.context), freeToken: token, callback: openInfo) }
    case let .comments(link, username, threadId, commentId): return .comments(link: link, username: username, context: context, threadId: threadId, commentId: commentId)
    case let .topic(link, username, threadId, commentId): return .topic(link: link, username: username, context: context, threadId: threadId, commentId: commentId)
    case let .botInvite(link, username): return openInfo.map { .botInvite(link: link, username: username, context: context, callback: $0) } ?? .nothing
    case let .inviteBotToGroup(link, username, action, rights, isChannel): return openInfo.map { .inviteBotToGroup(link: link, username: username, context: context, action: action.map(chatInitialAction), rights: rights, isChannel: isChannel, callback: $0) } ?? .nothing
    case let .shareUrl(link, url, text): return .shareUrl(link: link, context, url, text)
    case let .joinchat(link, invite): return openInfo.map { .joinchat(link: link, invite, context: context, callback: $0) } ?? .nothing
    case let .stickerPack(link, source, peerId): return .stickerPack(link: link, stickerPackSource(source), context: context, peerId: peerId)
    case let .confirmPhone(link, phone, hash): return .action(link, context) { $0.confirmPhone(phone, hash: hash) }
    case let .socks(link, settings): return applyProxy.map { .socks(link: link, settings, context: context, applyProxy: $0) } ?? .nothing
    case let .unsupportedScheme(link, path): return .unsupportedScheme(link: link, context: context, path: path)
    case let .applyLocalization(link, value): return .action(link, context) { $0.applyLocalization(value) }
    case let .wallpaper(link, preview): return .wallpaper(link: link, context: context, preview: preview)
    case let .theme(link, name): return .theme(link: link, context: context, name: name)
    case let .tonTransfer(link, _):
        if #available(macOS 10.15, *), WalletContext.transferAddress(from: link) == nil { return .nothing }
        return .action(link, context) {
            if #available(macOS 10.15, *) {
                withAvailableWallet(context: $0.context) { context, walletContext in
                    LoomScreens.present(WalletLoomScreens.transferScreen(link), context: context, state: ["initialAddress": .string(link)], native: ["wallet": walletContext])
                }
            }
        }
    case let .sendGrams(link, data):
        return .action(link, context) { resolver in
            if #available(macOS 10.15, *) {
                withAvailableWallet(context: resolver.context) { _, walletContext in
                    resolver.sendGrams(data, walletContext: walletContext)
                }
            }
        }
    case let .settings(link, section): return .settings(link: link, context: context, section: section)
    case let .invoice(link, slug): return .action(link, context) { $0.invoice(slug: slug, origin: InAppLinkOrigin($0.analyticsContext)) }
    case let .premiumOffer(link, ref): return .action(link, context) { $0.premiumOffer(ref) }
    case let .restorePurchase(link): return .action(link, context) { _ = findPremiumBoarding(in: $0.window)?.screen.handle("restore") }
    case let .dictator(link): return .action(link, context) { AppActions.perform(.settingsDictatorOpen, $0.context) }
    case let .urlAuth(link): return .urlAuth(link: link, context: context)
    case let .folder(link, slug): return .folder(link: link, slug: slug, context: context)
    case let .story(link, username, storyId, messageId): return .story(link: link, username: username, storyId: storyId, messageId: messageId, context: context)
    case let .boost(link, username): return .boost(link: link, username: username, context: context)
    case let .gift(link, slug): return .gift(link: link, slug: slug, context: context)
    case let .businessLink(link, slug): return .action(link, context) { $0.businessLink(slug) }
    case let .starsTopup(link, amount, purpose): return .action(link, context) { $0.starsTopup(amount, purpose: purpose) }
    case let .giftMarket(link, parameters): return .action(link, context) { $0.present(LoomScreens.modal("stars.marketplace", context: $0.context, native: ["marketLink": parameters])) }
    case let .multigift(link): return .action(link, context) { $0.chooseGiftRecipients() }
    case let .nft(link, slug): return .nft(link: link, slug: slug, context: context)
    case let .joinCall(link, slug): return .action(link, context) { $0.joinCall(slug) }
    case let .starsInfo(link, isTon):
        return .action(link, context) {
            LoomScreens.present("stars.list", context: $0.context, native: ["currency": isTon ? CurrencyAmount.Currency.ton : CurrencyAmount.Currency.stars, "source": Star_ListScreenSource.account], window: $0.window)
        }
    case let .auction(link, slug): return .action(link, context) { $0.auction(slug: slug) }
    case let .oauth(link, token): return .oauth(link: link, token: token, context: context)
    case let .createBot(link, managerUsername, botUsername, title):
        return .action(link, context) { $0.createBot(managerUsername, botUsername: botUsername, title: title) }
    case let .addStyle(link, slug): return .action(link, context) { $0.addStyle(slug) }
    case let .peer(link, peerId, messageId, openChat): return openInfo.map { .peerInfo(link: link, peerId: peerId, action: nil, openChat: openChat, postId: messageId, callback: openingKnownPeer(context: context, $0)) } ?? .nothing
    case .external, .nothing, .botCommand, .hashtag, .loginCode, .requestSecureId: return .nothing
    }
}

private func openingKnownPeer(context: AccountContext, _ open: @escaping LinkPeerCallback) -> LinkPeerCallback {
    return { peerId, openChat, messageId, action in
        let known: Signal<Bool, NoError> = context.account.postbox.transaction { transaction -> Bool in
            return transaction.getPeer(peerId) != nil
        }
        _ = (known |> deliverOnMainQueue).start(next: { known in
            if known {
                open(peerId, openChat, messageId, action)
            } else {
                LoomAppUI.toast(peerId.namespace == Namespaces.Peer.CloudUser ? L.alert.userDoesntExists : L.group.unavailable, for: context.window)
            }
        })
    }
}

private func stickerPackSource(_ source: ParsedStickerPack) -> StickerPackPreviewSource {
    switch source {
    case let .stickers(name): return .stickers(.name(name))
    case let .emoji(name): return .emoji(.name(name))
    }
}

private func chatInitialAction(_ action: ParsedChatLinkAction) -> ChatInitialAction {
    switch action {
    case let .start(parameter, behavior): return .start(parameter: parameter, behavior: behavior)
    case let .inputText(text, behavior): return .inputText(text: ChatTextInputState(inputText: text), behavior: behavior)
    case let .source(messageId, timecode): return .source(messageId, timecode)
    case let .joinVoiceChat(hash): return .joinVoiceChat(hash)
    case let .attachBot(bot, payload, choose): return .attachBot(bot, payload, choose)
    case let .makeWebview(appname, command): return .makeWebview(appname: appname, command: command)
    case let .album(album, mode): return .album(album: album, mode: mode == .stories ? .stories : .gifts)
    case let .openMedia(timecode): return .openMedia(timecode)
    case let .pollOption(data): return .pollOption(data)
    case .direct: return .direct
    }
}

func resolveInstantViewUrl(account: Account, url: String) -> Signal<inAppLink, NoError> {
    webpagePreview(account: account, urls: [url]) |> filter { $0 != .progress } |> mapToSignal { result in
        guard let webpage = result.result else { return .single(.external(link: url, false)) }
        guard case let .Loaded(content) = webpage.content else { return .complete() }
        guard content.instantPage != nil else { return .single(.external(link: url, false)) }
        let anchor = url.range(of: "#").flatMap { $0.upperBound == url.endIndex ? nil : String(url[$0.upperBound...]) }
        return .single(.instantView(link: url, webpage: webpage, anchor: anchor))
    }
}
