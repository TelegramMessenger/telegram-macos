import AppAnalytics
import ChatInputText
import ChatModeTypes
import Foundation
import LoomApp
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramUtils

public enum inAppLink {
    case external(link: String, Bool)
    case peerInfo(link: String, peerId: EnginePeer.Id, action: ChatInitialAction?, openChat: Bool, postId: Int32?, callback: LinkPeerOpener)
    case followResolvedName(link: String, username: String, postId: Int32?, forceProfile: Bool, context: any AccountContextProtocol, action: ChatInitialAction?, callback: LinkPeerOpener)
    case botCommand(String, (String) -> Void)
    case callback(String, (String) -> Void, LinkType = .plain)
    case code(String, (String) -> Void)
    case hashtag(String, (String) -> Void)
    case socks(link: String, ProxyServerSettings, context: any AccountContextProtocol, applyProxy: (ProxyServerSettings) -> Void)
    case passportUnavailable(link: String, context: (any AccountContextProtocol)?, cancellationURL: String?)
    case loginCode(link: String, code: String)
    case route(ParsedInAppLink, any AccountContextProtocol, open: LinkPeerOpener = { _, _, _, _ in })
    case nothing

    public static var walletLink: (String, ParsedInAppLink, any AccountContextProtocol) -> inAppLink? = { _, _, _ in nil }
    public static var execute: (inAppLink, AnalyticsContext?) -> Void = { _, _ in }
    public static var executeTracked: ((inAppLink, @escaping (EngineFeedAction) -> Void) -> Void)?

    public var link: String {
        switch self {
        case let .external(url, _): return url.hasPrefix("mailto:") ? url.replacingOccurrences(of: "mailto:", with: "") : url
        case let .peerInfo(url, _, _, _, _, _), let .followResolvedName(url, _, _, _, _, _, _), let .socks(url, _, _, _), let .passportUnavailable(url, _, _),
             let .botCommand(url, _), let .callback(url, _, _), let .code(url, _), let .hashtag(url, _), let .loginCode(url, _): return url
        case let .route(route, _, _): return route.link
        case .nothing: return ""
        }
    }

    public var copied: String? {
        switch self {
        case .code, .hashtag, .callback: return nil
        default: return link
        }
    }

    public func open(analyticsContext: AnalyticsContext? = nil) {
        if case let .external(url, _) = self { ChatAgentHooks.observe?(nil, "", .linkOpened(url: url)) }
        guard let analyticsContext else { return Self.execute(self, nil) }
        analyticsContext.withChatPresentation { Self.execute(self, analyticsContext) }
    }
}

public func inApp(for url: NSString, context: (any AccountContextProtocol)? = nil, peerId: EnginePeer.Id? = nil, messageId: EngineMessage.Id? = nil, openInfo: LinkPeerOpener? = nil, hashtag: ((String) -> Void)? = nil, command: ((String) -> Void)? = nil, applyProxy: ((ProxyServerSettings) -> Void)? = nil, confirm: Bool = false) -> inAppLink {
    if let route = passportUnavailableRoute(url as String) {
        return .passportUnavailable(link: route.link, context: context, cancellationURL: route.cancellationURL)
    }
    let parsed = parseInAppLink(url, options: InAppLinkParsingOptions(peerId: peerId, messageId: messageId, urlAuthDomains: context.map { linkAuthenticationDomains(in: $0.appConfiguration) } ?? [],
        hasContext: context != nil, hasOpenInfo: openInfo != nil, hasHashtag: hashtag != nil, hasCommand: command != nil, hasApplyProxy: applyProxy != nil, confirm: confirm))
    if let context, let link = inAppLink.walletLink(url as String, parsed, context) { return link }
    switch parsed {
    case let .external(link, confirm): return .external(link: link, confirm)
    case let .botCommand(value): return command.map { .botCommand(value, $0) } ?? .nothing
    case let .hashtag(value): return hashtag.map { .hashtag(value, $0) } ?? .nothing
    case let .loginCode(link, code): return .loginCode(link: link, code: code)
    case let .requestSecureId(link, value): return .passportUnavailable(link: link, context: context, cancellationURL: value.cancellationURL)
    default: break
    }
    guard let context else { return .nothing }
    switch parsed {
    case .nothing: return .nothing
    case let .followResolvedName(link, username, postId, forceProfile, action):
        return openInfo.map { .followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action.map(ChatInitialAction.init), callback: $0) } ?? .nothing
    case let .socks(link, settings): return applyProxy.map { .socks(link: link, settings, context: context, applyProxy: $0) } ?? .nothing
    case .contactToken, .noPaidMessagesToken, .botInvite, .inviteBotToGroup, .joinchat, .peer: return openInfo.map { .route(parsed, context, open: $0) } ?? .nothing
    default: return .route(parsed, context)
    }
}

public func linkValues(in string: String, type: [MessageTextEntityType], dotInMention: Bool = false, onlyInApp: Bool = false, context: (any AccountContextProtocol)? = nil, openInfo: LinkPeerOpener? = nil, hashtag: ((String) -> Void)? = nil, command: ((String) -> Void)? = nil, applyProxy: ((ProxyServerSettings) -> Void)? = nil) -> [(range: NSRange, value: Any)] {
    let allowed = ["telegram.org", "telegram.dog", "telegram.me", "telegra.ph", "telesco.pe"]
    return detectedTextLinks(in: string, mentions: type.contains(.Mention), hashtags: type.contains(.Hashtag), commands: type.contains(.BotCommand), dotInMention: dotInMention).compactMap { detected in
        let external = (range: detected.range, value: inAppLink.external(link: detected.text, false) as Any)
        guard let context else { return onlyInApp ? nil : external }
        let link = inApp(for: detected.text as NSString, context: context, openInfo: openInfo, hashtag: hashtag, command: command, applyProxy: applyProxy)
        guard onlyInApp, case let .external(address, _) = link else { return (detected.range, link) }
        guard let url = URL(string: address) else { return nil }
        return allowed.contains(address) || url.host.map(allowed.contains) == true ? external : nil
    }
}

public func linkCopyTitle(_ type: LinkType) -> String { (LinkHooks.executor as? TextViewInteractions)?.localizeLinkCopy(type) ?? "" }

private extension ChatInitialAction {
    init(_ action: ParsedChatLinkAction) {
        switch action {
        case let .start(parameter, behavior): self = .start(parameter: parameter, behavior: behavior)
        case let .inputText(text, behavior): self = .inputText(text: ChatTextInputState(inputText: text), behavior: behavior)
        case let .source(messageId, timecode): self = .source(messageId, timecode)
        case let .joinVoiceChat(hash): self = .joinVoiceChat(hash)
        case let .attachBot(bot, payload, choose): self = .attachBot(bot, payload, choose)
        case let .makeWebview(appname, command): self = .makeWebview(appname: appname, command: command)
        case let .album(album, mode): self = .album(album: album, mode: mode == .stories ? .stories : .gifts)
        case let .openMedia(timecode): self = .openMedia(timecode)
        case let .pollOption(data): self = .pollOption(data)
        case .direct: self = .direct
        }
    }
}
