import AppAnalytics
import AuthUI
import ChatCore
import ChatUI
import ChatModeTypes
import HiddenChats
import Foundation
import FoundationUtils
import InputDataUI
import LockdownDialogs
import LockdownMode
import PeerInfoUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramLinks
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
    let handlesPluginLinks: Bool
    public var loginCode: (String) -> Void = { _ in }

    public init(window: @escaping () -> PlatformWindow, handlesPluginLinks: Bool = false) {
        self.window = window
        self.handlesPluginLinks = handlesPluginLinks
    }

    public fileprivate(set) static var shared: AppLinks! = nil

    var current: (any AppAccountContext)? { accounts().first }

    public static func walletOnrampNavigation(_ context: any AppAccountContext, _ url: String) -> (() -> Void)? {
        let link = context.chatLink(url)
        guard case .followResolvedName = link else { return nil }
        return { execute(inapp: link, window: context.window) }
    }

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

public func installLinks(_ links: AppLinks) {
    AppLinks.shared = links
    LinkHooks.openExternalLink = { execute(inapp: .external(link: $0, $1)) }
    LinkHooks.makeLink = { address, isMarkdown in
        guard isMarkdown else { return inAppLink.external(link: address, false) }
        return inApp(for: address.nsstring, context: AppLinks.shared.current, openInfo: { peerId, _, _, _ in AppLinks.shared.current?.pushChat(peerId) })
    }
    inAppLink.execute = { execute(inapp: $0, analyticsContext: $1) }
    inAppLink.executeTracked = executeTrackedFeedMessageLink
    inAppLink.walletLink = { url, parsed, context in
        guard let wallet = AppLinks.shared.wallet, let context = context as? any AppAccountContext else { return nil }
        let source = normalizedTelegramLinkQuery(url)
        if wallet.connects(source, context) { return .callback(source) { wallet.connect($0, context) } }
        if case let .tonTransfer(link, _) = parsed, !wallet.transfers(link) { return .nothing }
        return nil
    }
    installLinkActions()
}

private func installLinkActions() {
    AppHooks.register(.linkOpen, or: ()) { context, input in
        let (link, window, confirm, analyticsContext, completed, openInfo) = input
        if let link = link as? inAppLink { execute(inapp: link, window: window, closesWindow: true, afterComplete: completed) }
        if let url = link as? String { context.openLink(url, window: window, closesWindow: true, confirm: confirm, openInfo: openInfo, completed: completed, analyticsContext: analyticsContext) }
    }
    AppActions.register(.linkInText) { entityLinkValue($1.0, $1.1, at: $1.2, context: $0, openInfo: $1.3) }
    AppActions.register(.aboutFeatureOpenLink) { context, input in
        let (link, origin) = input
        let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
        let presentation = current.beginPresentation()
        defer { presentation.end() }
        let parsed = inApp(for: link.nsstring, context: context, openInfo: { peerId, toChat, messageId, action in
            let destination = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
            let presentation = destination.beginPresentation()
            defer { presentation.end() }
            openLinkedPeer(context, peerId, toChat: toChat || action != nil, messageId: messageId, action: action, origin: destination) {
                context.pushChat(peerId, focus: $0, action: $1, analyticsContext: destination)
            }
            context.window.makeKeyAndOrderFront(nil)
        }, confirm: false)
        parsed.open(analyticsContext: current)
        if case .external = parsed { return false } else { return true }
    }
    AppHooks.register(.browserClassifyLink, or: .other) { context, url in
        if AppLinks.shared.wallet?.isConnect(normalizedTelegramLinkQuery(url)) == true { return .tonConnect }
        if case let .route(.tonsite(link), _, _) = inApp(for: url.nsstring, context: context) { return .tonsite(link) }
        return .other
    }
    AppHooks.register(.browserOpenLink, or: ()) { context, input in
        let (url, window, confirm, navigatedAway) = input
        let link = inApp(for: url.nsstring, context: context, openInfo: { peerId, toChat, messageId, action in
            if AppLinks.shared.isClosed(context) { return }
            openLinkedPeer(context, peerId, toChat: toChat || action != nil, messageId: messageId, action: action, focuses: true) {
                context.openChat(.peer(peerId), focus: $0, action: $1, additional: true, opened: { $0.window?.makeKeyAndOrderFront(nil) })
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
    AppHooks.register(.instantPageOpenUrl, or: ()) { context, input in
        let (url, webpageId, confirm, window, progress, setDisposable) = input
        setDisposable(nil)
        progress(0.07)
        let result = inApp(for: url.nsstring, context: context, openInfo: { peerId, toChat, messageId, action in
            openLinkedPeer(context, peerId, toChat: toChat, messageId: messageId, action: action) { context.openChat(.peer(peerId), focus: $0, action: $1) }
        }, applyProxy: { applyExternalProxy($0, accountManager: context.sharedContext.accountManager) }, confirm: confirm)
        if case let .external(externalUrl, _) = result, let webpageId, LockdownMode.effectiveRule(for: .links) == .allow {
            let anchor = externalUrl.range(of: "#").map { String(externalUrl[$0.upperBound...]) }
            setDisposable((webpagePreviewWithProgress(account: context.account, urls: [externalUrl], webpageId: webpageId) |> deliverOnMainQueue).start(next: { [weak window] answer in
                if case let .progress(value) = answer {
                    return progress(CGFloat(0.07 + value * (1.0 - 0.07)))
                }
                progress(1.0)
                guard case let .result(webpage?) = answer else {
                    return execute(inapp: result, window: window)
                }
                BrowserStateContext.get(context).open(tab: .instantView(url: externalUrl, webPage: webpage.webpage, anchor: anchor))
            }))
        } else {
            progress(1.0)
            execute(inapp: result, window: window)
        }
    }
}

private func refusesProxyLink(_ url: String) -> Bool {
    guard ["tg://proxy", "tg://socks", "tg://webproxy"].contains(where: url.lowercased().hasPrefix),
          proxySettings(from: url).0.map({ !$0.host.isEmpty && (1 ... 65535).contains($0.port) }) != true else { return false }
    LoomAppUI.info(L.proxySettings.invalidClipboard, for: AppLinks.shared.window())
    return true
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
    func chatLink(_ url: String) -> inAppLink {
        inApp(for: url.nsstring, context: self, openInfo: { self.pushChat($0, focus: .init(messageId: $2), action: $3) })
    }

    func openLink(_ url: String, window: PlatformWindow? = nil, closesWindow: Bool = false, confirm: Bool = false, focuses: Bool = false, openInfo: LinkPeerOpener? = nil, completed: @escaping (Bool) -> Void = { _ in }, analyticsContext: AnalyticsContext? = nil) {
        execute(inapp: inApp(for: url.nsstring, context: self, openInfo: openInfo ?? { peerId, toChat, messageId, action in
            openLinkedPeer(self, peerId, toChat: toChat || messageId != nil || action != nil, messageId: messageId, action: action) { self.pushChat(peerId, focus: $0, action: $1) }
            if focuses { self.window.makeKeyAndOrderFront(nil) }
        }, confirm: confirm), window: window, closesWindow: closesWindow, afterComplete: completed, analyticsContext: analyticsContext)
    }
}

#if DEBUG
public enum InspectorRouteError: Error { case badArgument(String), notFound(String), noChat, unknown }

private let inspectorProfile = MetaDisposable()

public extension AppAccountContext {
    func openInspectorRoute(_ route: String, stressSeed: String?) throws {
        let visibility = HiddenChatsContext.context(for: account).current
        func peer(_ text: String) throws -> EnginePeer.Id {
            let namespaces = ["user": Namespaces.Peer.CloudUser, "group": Namespaces.Peer.CloudGroup, "channel": Namespaces.Peer.CloudChannel]
            let parts = text.split(separator: ":")
            let id: EnginePeer.Id
            if parts.count == 2, let value = Int64(parts[1]), let namespace = namespaces[String(parts[0])] {
                id = EnginePeer.Id(namespace: namespace, id: ._internalFromInt64Value(value))
            } else if let value = Int64(text) { id = EnginePeer.Id(value) }
            else { throw InspectorRouteError.badArgument("peer") }
            guard visibility.isVisible(id) else { throw InspectorRouteError.notFound("Peer \(text)") }
            return id
        }
        func link(_ url: String) {
            openLink(url, openInfo: { peerId, _, _, _ in
                if visibility.isVisible(peerId) { self.pushChat(peerId) }
            })
        }
        let lower = route.lowercased()
        if lower.hasPrefix("tg://") || lower.hasPrefix("http://") || lower.hasPrefix("https://") { link(route) }
        else if route.hasPrefix("@") { link("https://t.me/" + route.dropFirst()) }
        else if lower == "settings" || lower.hasPrefix("settings/") { link("tg://" + route) }
        else if lower.hasPrefix("chat:") {
            openChat(.peer(try peer(String(route.dropFirst(5)))))
        } else if lower.hasPrefix("message:") {
            let rest = route.dropFirst(8)
            guard let split = rest.lastIndex(of: ":"), let id = Int32(rest[rest.index(after: split)...]) else { throw InspectorRouteError.badArgument("route") }
            let peerId = try peer(String(rest[..<split]))
            openChat(.peer(peerId), focus: ChatFocusTarget(messageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)))
        } else if lower == "stress-photo", let stressSeed, let chat = ChatController<Self>.binding(bindings.rootNavigation().controller) {
            chat.chatInteraction.showPreviewSender([URL(fileURLWithPath: stressSeed).appendingPathComponent("photo.jpg")], true, nil)
        } else if lower == "select" {
            guard let chat = ChatController<Self>.binding(bindings.rootNavigation().controller) else { throw InspectorRouteError.noChat }
            chat.toggleSelection()
        } else if lower.hasPrefix("profile:") {
            inspectorProfile.set((engine.data.storedPeer(try peer(String(route.dropFirst(8)))) |> deliverOnMainQueue).start(next: { peer in
                guard let peer else { return }
                self.bindings.rootNavigation().push(PeerInfoSession(context: self, peer: peer._asPeer()).makePage())
            }))
        } else { throw InspectorRouteError.unknown }
    }
}
#endif

public extension AppLinks {
    static func accepts(_ link: String) -> Bool {
        if link.lowercased().hasPrefix("tg:") { return true }
        guard let parts = URLComponents(string: link), ["http", "https"].contains(parts.scheme?.lowercased()), let host = parts.host?.lowercased() else { return false }
        return ["t.me", "telegram.me", "telegram.dog"].contains(host) || host.hasSuffix(".t.me")
    }

    static func open(_ url: String, startsInteractively: Bool = false, in context: any AppAccountContext) {
        if refusesProxyLink(url) { return }
        var forcesProfile = false
        let link = inApp(for: url as NSString, context: context, openInfo: { peerId, _, postId, action in
            let initialAction: ChatInitialAction? = if startsInteractively, case let .start(parameter, _)? = action { .start(parameter: parameter, behavior: .interactive) } else { action }
            confirmLockdownChat(context: context, peerId: peerId) {
                openLinkedPeer(context, peerId, toChat: !forcesProfile, messageId: postId, action: initialAction) {
                    LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], native: ["focus": $0 as Any, "action": $1 as Any], presentation: .push)
                }
            }
        }, applyProxy: { applyExternalProxy($0, accountManager: context.sharedContext.accountManager) })
        if case .followResolvedName(_, _, _, true, _, _, _) = link { forcesProfile = true }
        execute(inapp: link, isExternal: true)
    }

    static func openSignedOut(_ url: String, accountManager: AccountManager<TelegramAccountManagerTypes>) -> Bool {
        if refusesProxyLink(url) { return true }
        let (proxy, isProxy) = proxySettings(from: url)
        if let proxy { applyExternalProxy(proxy, accountManager: accountManager) }
        guard let route = passportUnavailableRoute(url) else { return isProxy }
        showPassportUnavailable(for: shared.window(), cancellationURL: route.cancellationURL)
        return true
    }
}

private func openLinkedPeer(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, toChat: Bool, messageId: EngineMessage.Id?, action: ChatInitialAction?, origin: AnalyticsContext? = nil, focuses: Bool = false, chat: (ChatFocusTarget?, ChatInitialAction?) -> Void) {
    if case let .album(id, mode) = action {
        pushProfile(context, peerId, media: mode, album: id, origin: origin)
    } else if toChat {
        return chat(.init(messageId: messageId), action)
    } else {
        context.openProfile(peerId)
    }
    if focuses { context.window.makeKeyAndOrderFront(nil) }
}

private func entityLinkValue(_ entities: [MessageTextEntity], _ text: String, at location: Int, context: any AccountContextProtocol,
                             openInfo: @escaping (EnginePeer.Id, Bool, EngineMessage.Id?, ChatInitialAction?) -> Void) -> Any? {
    let source = text.sortedMarks as NSString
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
