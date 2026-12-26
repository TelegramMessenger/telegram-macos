import AppAnalytics
import AuthUI
import ChatCore
import ChatModeTypes
import FeatureNavigation
import HiddenChats
import Foundation
import InputDataUI
import InstantPageUI
import LockdownDialogs
import LockdownMode
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramLinks
import TelegramMedia
import TelegramUtils
import WebAppUI

public protocol WalletLinks {
    func isConnect(_ link: String) -> Bool
    func connects(_ link: String, _ context: any AppAccountContext) -> Bool
    func connect(_ link: String, _ context: any AppAccountContext)
    func transfers(_ link: String) -> Bool
    func transfer(_ link: String, _ resolver: LinkResolver)
    func send(_ request: ParsedSendGramsLink, _ resolver: LinkResolver)
}

public struct AppLinks {
    public var accounts: () -> [any AppAccountContext] = { [] }
    public var isClosed: (any AppAccountContext) -> Bool = { _ in false }
    public var window: () -> PlatformWindow
    public var wallet: (any WalletLinks)?
    public var plugin: (String, any AppAccountContext) -> Bool = { _, _ in false }
    public var loginCode: (String) -> Void = { _ in }
    public var update: (Bool) -> Void = { _ in }

    public init(window: @escaping () -> PlatformWindow) { self.window = window }

    public private(set) static var shared: AppLinks! = nil
    static func install(_ links: AppLinks) { shared = links }

    var current: (any AppAccountContext)? { accounts().first }

    func trusts(_ host: String) -> Bool {
        (current?.appConfiguration.data?["whitelisted_domains"] as? [String] ?? []).contains(host)
    }

    func signedIn(_ url: String) -> String? {
        let accounts = accounts()
        guard let key = Platform.current.application.keyWindow, let context = accounts.first(where: { $0.window === key }) else { return nil }
        let hiddenChats = HiddenChatsContext.context(for: context.account)
        return HiddenChatsAutologinGuard.apply(to: url, isProtected: { HiddenChatsAutologinGuard.isProtected(hiddenChats.currentIfLoaded) }, token: { context.autologinToken }) { link, token in
            guard let domains = context.appConfiguration.data?["autologin_domains"] as? [String] else { return nil }
            return autologinLink(link, token: token, domains: domains, isTestServer: current?.account.testingEnvironment ?? false)
        }
    }
}

extension inAppLink: ChatHistoryInAppLinkValue {
    public var chatHistoryInAppLink: ChatHistoryInAppLink {
        switch self {
        case let .external(url, confirm): return .external(link: url, confirm)
        case let .followResolvedName(url, username, postId, forceProfile, context, action, callback):
            return .followResolvedName(link: url, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action, callback: callback)
        case let .botInvite(url, _, _, _): return .botInvite(link: url)
        case let .joinchat(url, _, _, _): return .joinchat(link: url)
        case let .wallpaper(url, context, preview): return .wallpaper(link: url, context: context, preview: preview)
        case let .theme(url, _, _), let .instantView(url, _, _): return .preview(link: url)
        case .comments: return .comments
        case .folder: return .folder
        case .story: return .story
        case .boost: return .boost
        default: return .other
        }
    }
}

public func installLinks(_ links: AppLinks) {
    AppLinks.install(links)
    LinkHooks.install(LinkHooks(callbackLink: inAppLink.callback, openExternalLink: { execute(inapp: .external(link: $0, $1)) }, markdownLink: { contents in
        inApp(for: contents.nsstring, context: AppLinks.shared.current, openInfo: { peerId, _, _, _ in AppLinks.shared.current?.pushChat(peerId) })
    }, externalLink: inAppLink.external, copiedLinkURL: { value in
        switch value as? inAppLink {
        case .code, .hashtag, .callback, nil: return nil
        case let link?: return link.link
        }
    }))
    installChatLinks()
    installLinkActions()
}

private func installChatLinks() {
    ChatHistoryLink.peerInfoLink = inAppLink.peerInfo
    ChatHistoryLink.followResolvedNameLink = { inAppLink.followResolvedName(link: $0, username: $1, postId: $2, forceProfile: $3, context: $4 as! any AppAccountContext, action: $5, callback: $6) }
    ChatHistoryLink.botCommand = inAppLink.botCommand
    ChatHistoryLink.code = inAppLink.code
    ChatHistoryLink.hashtag = inAppLink.hashtag
    ChatHistoryLink.externalLink = inAppLink.external
    ChatHistoryLink.giftLink = { inAppLink.gift(link: $0, slug: $1, context: $2 as! any AppAccountContext) }
    ChatHistoryLink.inAppLink = { inApp(for: $0, context: $1 as? any AppAccountContext, peerId: $2, messageId: $3, openInfo: $4, hashtag: $5, command: $6, applyProxy: $7, confirm: $8) }
    ChatHistoryLink.executeLink = { execute(inapp: $0 as! inAppLink, analyticsContext: $1) }
    ChatHistoryLink.executeTrackedMessageLink = { executeTrackedFeedMessageLink($0, report: $1) }
    ChatHistoryLink.detectedLinks = { detectedLinkValues(in: $0, type: $1, onlyInApp: $2, context: $3 as? any AppAccountContext, openInfo: $4, hashtag: $5, command: $6, applyProxy: $7, dotInMention: $8) }
    ChatHistoryLink.copyText = copyContextText
}

private func installLinkActions() {
    AppHooks.register(.linkOpen, or: ()) { $0.openLink($1.0, confirm: $1.1, openInfo: $1.4, completed: $1.3, analyticsContext: $1.2) }
    AppActions.register(.linkInText) { entityLinkValue($1.0, $1.1, at: $1.2, context: $0, openInfo: $1.3) }
    AppActions.register(.aboutFeatureOpenLink) { context, input in
        let (link, origin) = input
        let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
        let presentation = current.beginPresentation()
        defer { presentation.end() }
        let parsed = ChatHistoryLink.inApp(for: link.nsstring, context: context, openInfo: { peerId, toChat, messageId, initialAction in
            let destination = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
            let presentation = destination.beginPresentation()
            defer { presentation.end() }
            if toChat || initialAction != nil {
                context.pushChat(peerId, focus: .init(messageId: messageId), action: initialAction, analyticsContext: destination)
            } else {
                context.openProfile(peerId)
            }
            context.window.makeKeyAndOrderFront(nil)
        }, confirm: false)
        ChatHistoryLink.execute(inapp: parsed, analyticsContext: current)
        if case .external = parsed.chatHistoryInAppLink { return false }
        return true
    }
    AppHooks.register(.browserClassifyLink, or: .other) { context, url in
        if AppLinks.shared.wallet?.isConnect(normalizedTelegramLinkQuery(url)) == true { return .tonConnect }
        switch inApp(for: url.nsstring, context: context) {
        case .external: return .external
        case .shareUrl: return .shareUrl
        case let .tonsite(link, _): return .tonsite(link)
        case .instantView: return .instantView
        default: return .other
        }
    }
    AppHooks.register(.browserOpenLink, or: ()) { context, input in
        let (url, window, confirm, navigatedAway) = input
        let link = inApp(for: url.nsstring, context: context, openInfo: { peerId, toChat, messageId, initialAction in
            if AppLinks.shared.isClosed(context) { return }
            if toChat || initialAction != nil {
                context.openChat(.peer(peerId), focus: .init(messageId: messageId), action: initialAction, additional: true, opened: { $0.window?.makeKeyAndOrderFront(nil) })
            } else {
                context.openProfile(peerId)
                context.window.makeKeyAndOrderFront(nil)
            }
            navigatedAway()
        }, hashtag: nil, command: nil, applyProxy: { proxy in
            context.window.makeKeyAndOrderFront(nil)
            applyExternalProxy(proxy, accountManager: context.sharedContext.accountManager)
        }, confirm: confirm)
        execute(inapp: link, window: window)
    }
    AppHooks.register(.browserOpenTelegramLink, or: ()) { context, input in
        let (url, window, navigatedAway) = input
        let path = URL(string: url)?.pathComponents
        let isMTProto = path == ["/", "proxy"]
        if isMTProto || path == ["/", "socks"] {
            let link = inApp(for: url.nsstring, context: context, applyProxy: { proxy in
                guard let mainWindow = AppLinks.shared.current?.window else { return }
                mainWindow.deminiaturize(nil)
                mainWindow.makeKeyAndOrderFront(nil)
                applyExternalProxy(proxy, accountManager: context.sharedContext.accountManager)
            })
            if case let .socks(_, settings, _, _) = link,
               (1...65535).contains(settings.port),
               !settings.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                switch (isMTProto, settings.connection) {
                case (true, .mtp), (false, .socks5):
                    execute(inapp: link, window: window)
                    return
                default: break
                }
            }
        }
        AppActions.perform(.browserOpenLink, context, (url, window, false, navigatedAway))
    }
    AppHooks.register(.browserResolveInstantView, or: .single(nil)) { context, url in
        resolveInstantViewUrl(account: context.account, url: url) |> map { result in
            if case let .instantView(_, webPage, _) = result { return webPage }
            return nil
        }
    }
    AppHooks.register(.instantPageOpenUrl, or: ()) { context, input in
        let (url, webpageId, progress, setDisposable) = input
        setDisposable(nil)
        progress(0.07)
        let result = inApp(for: url.nsstring, context: context, openInfo: { $1 ? context.openChat(.peer($0), focus: .init(messageId: $2), action: $3) : context.openProfile($0) }, applyProxy: { applyExternalProxy($0, accountManager: context.sharedContext.accountManager) })
        if case let .external(externalUrl, _) = result, let webpageId, LockdownMode.effectiveRule(for: .links) == .allow {
            let anchor = externalUrl.range(of: "#").map { String(externalUrl[$0.upperBound...]) }
            setDisposable((webpagePreviewWithProgress(account: context.account, urls: [externalUrl], webpageId: webpageId) |> deliverOnMainQueue).start(next: { result in
                switch result {
                case let .result(webpage):
                    if let webpage {
                        progress(1.0)
                        BrowserStateContext.get(context).open(tab: .instantView(url: externalUrl, webPage: webpage.webpage, anchor: anchor))
                    }
                case let .progress(value):
                    progress(CGFloat(0.07 + value * (1.0 - 0.07)))
                }
            }))
        } else {
            progress(1.0)
            execute(inapp: result)
        }
    }
}

public func applyExternalProxy(_ server: ProxyServerSettings, accountManager: AccountManager<TelegramAccountManagerTypes>) {
    guard let context = AppLinks.shared.current else {
        guard LoomAppDataAccountBackend.acceptsProxy(server) else { return }
        confirmProxyBeforeSignIn(server, for: AppLinks.shared.window()) { LoomAppDataAccountBackend.connectProxy(server, accountManager: accountManager) }
        return
    }
    LoomScreens.present("proxy.alert", context: context, state: ["server": LoomAppDataAccountBackend.proxyServerRecord(server)], style: .alert)
}

public extension AppAccountContext {
    func openLink(_ url: String, window: PlatformWindow? = nil, confirm: Bool = false, focuses: Bool = false, openInfo: LinkPeerCallback? = nil, completed: @escaping (Bool) -> Void = { _ in }, analyticsContext: AnalyticsContext? = nil) {
        execute(inapp: inApp(for: url.nsstring, context: self, openInfo: openInfo ?? { peerId, toChat, messageId, action in
            toChat || messageId != nil || action != nil ? self.pushChat(peerId, focus: .init(messageId: messageId), action: action) : self.openProfile(peerId)
            if focuses { self.window.makeKeyAndOrderFront(nil) }
        }, confirm: confirm), window: window, afterComplete: completed, analyticsContext: analyticsContext)
    }
}

public extension AppLinks {
    static func accepts(_ link: String) -> Bool {
        if link.lowercased().hasPrefix("tg:") { return true }
        guard let parts = URLComponents(string: link), ["http", "https"].contains(parts.scheme?.lowercased()), let host = parts.host?.lowercased() else { return false }
        return ["t.me", "telegram.me", "telegram.dog"].contains(host) || host.hasSuffix(".t.me")
    }

    static func open(_ url: String, startsInteractively: Bool = false, in context: any AppAccountContext) {
        let link = inApp(for: url as NSString, context: context, openInfo: { peerId, _, postId, action in
            var action = action
            if startsInteractively, case let .start(parameter, _)? = action { action = .start(parameter: parameter, behavior: .interactive) }
            let initialAction = action
            confirmLockdownChat(context: context, peerId: peerId) {
                LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], native: ["focus": ChatFocusTarget(messageId: postId) as Any, "action": initialAction as Any], presentation: .push)
            }
        }, applyProxy: { applyExternalProxy($0, accountManager: context.sharedContext.accountManager) })
        execute(inapp: link, isExternal: true)
    }

    static func openSignedOut(_ url: String, accountManager: AccountManager<TelegramAccountManagerTypes>) -> Bool {
        let (proxy, isProxy) = proxySettings(from: url)
        if let proxy {
            applyExternalProxy(proxy, accountManager: accountManager)
        } else if isProxy {
            _ = updateProxySettingsInteractively(accountManager: accountManager) { ProxySettings(enabled: $0.enabled, servers: $0.servers, activeServer: nil, useForCalls: $0.useForCalls) }.start()
        }
        guard let route = passportUnavailableRoute(url) else { return isProxy }
        showPassportUnavailable(for: shared.window(), cancellationURL: route.cancellationURL)
        return true
    }
}

private func entityLinkValue(_ entities: [MessageTextEntity], _ text: String, at location: Int, context: any AccountContextProtocol,
                             openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Any? {
    let source = text.normalizedMarkOrder as NSString
    let covering = concatMessageAttributes(entities)
        .filter { $0.range.lowerBound <= location && location < min($0.range.upperBound, source.length) }
        .sorted { $0.range.lowerBound < $1.range.lowerBound }
    for entity in covering {
        let range = NSRange(location: entity.range.lowerBound, length: min(entity.range.upperBound, source.length) - entity.range.lowerBound)
        if let value = ChatMessageEntities.linkValue(entity.type, text: source.substring(with: range), message: nil, context: context, openInfo: openInfo,
                                                     botCommand: { _ in }, hashtag: { _ in }, applyProxy: { _ in }, openBank: { _ in },
                                                     openPhoneNumber: nil, openTonAddress: nil, confirm: true) { return value }
    }
    return nil
}
