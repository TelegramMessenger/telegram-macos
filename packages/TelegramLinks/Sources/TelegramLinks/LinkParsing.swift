import Foundation
import TelegramCore
import NetworkPrimitives
import Strings
import TelegramRust

public let telegram_me: [String] = telegramWebHosts.map { $0 + "/" }
let telegram_scheme: String = "tg://"

let keyURLSecret = "secret"
let keyURLHost = "server"
let keyURLPort = "port"
let keyURLUser = "user"
let keyURLPass = "pass"

public let privateTelegramPeerPrefix = "_private_"
public let legacyPassportUsername = "telegrampassport"

private func dropPrefix(_ string: String, _ prefix: String) -> String? {
    string.hasPrefix(prefix) ? String(string.dropFirst(prefix.count)) : nil
}

func parseProxySettings(_ vars: [String: String], mtp: Bool, escapeCredentials: Bool = false) -> ProxyServerSettings? {
    guard let rawServer = vars[keyURLHost], let rawPort = vars[keyURLPort], let port = Int32(rawPort) else { return nil }
    let server = escape(with: rawServer)
    if mtp {
        guard let rawSecret = vars[keyURLSecret], let secret = MTProxySecret.parse(rawSecret)?.serialize() else { return nil }
        return ProxyServerSettings(host: server, port: port, connection: .mtp(secret: secret))
    }
    let user = vars[keyURLUser].map { escapeCredentials ? escape(with: $0) : $0 }
    let pass = vars[keyURLPass].map { escapeCredentials ? escape(with: $0) : $0 }
    return ProxyServerSettings(host: server, port: port, connection: .socks5(username: user, password: pass))
}

public func passportUnavailableRoute(_ link: String) -> (link: String, cancellationURL: String?)? {
    guard link.range(of: "passport", options: .caseInsensitive) != nil || link.contains("%") else { return nil }
    let normalized = normalizedTelegramLinkQuery(link)
    let address = normalized.prefix(while: { $0 != "?" && $0 != "#" })
    guard let components = URLComponents(string: address.contains("://") ? normalized : "https://" + normalized),
          let host = components.host?.lowercased() else {
        return nil
    }
    let path = components.path
    switch components.scheme?.lowercased() {
    case "tg", "telegram":
        guard path.isEmpty || path == "/" else { return nil }
        if host != "passport" {
            guard host == "resolve", components.queryItems?.contains(where: {
                ($0.name == "domain" || $0.name == "username") && $0.value?.lowercased() == legacyPassportUsername
            }) == true else { return nil }
        }
    case "http", "https":
        if host == "\(legacyPassportUsername).t.me" {
            guard path.isEmpty || path == "/" else { return nil }
        } else {
            guard isTelegramWebHost(host),
                  ["/passport", "/passport/", "/\(legacyPassportUsername)", "/\(legacyPassportUsername)/"].contains(path.lowercased()) else { return nil }
        }
    default:
        return nil
    }
    if let query = components.percentEncodedQuery,
       case let .requestSecureId(_, request) = parseInAppLink("tg://passport?\(query)" as NSString, options: .init(hasContext: true)) {
        return (link, request.cancellationURL)
    }
    return (link, nil)
}

public func normalizeURLScheme(_ url: NSString) -> NSString {
    let string = url as String
    guard let colon = string.firstIndex(of: ":") else { return url }
    let scheme = String(string[..<colon])
    guard let first = scheme.first, first.isLetter, scheme.count > 1,
          scheme.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" }) else {
        return url
    }
    let lowered = scheme.lowercased()
    return lowered == scheme ? url : (lowered + string[colon...]) as NSString
}

private func completeTelegramScheme(_ url: NSString) -> NSString {
    guard let path = dropPrefix(url as String, "tg:"), !path.hasPrefix("/") else { return url }
    return (telegram_scheme + path) as NSString
}

private func lowercaseTelegramHost(_ url: NSString) -> NSString {
    let string = url as String
    var start = string.startIndex
    if let separator = string.range(of: "://") {
        guard ["http", "https"].contains(String(string[..<separator.lowerBound])) else { return url }
        start = separator.upperBound
    }
    let host = string[start...].prefix { $0 != "/" && $0 != "?" && $0 != "#" }
    let lowered = host.lowercased()
    let isDomain = isTelegramWebHost(lowered)
    guard isDomain || lowered.hasSuffix(".t.me") else { return url }
    let domain = isDomain ? host : host.suffix(".t.me".count)
    return string.replacingCharacters(in: domain.startIndex..<domain.endIndex, with: domain.lowercased()) as NSString
}

private let reservedSubdomains: Set<String> = [
    "addemoji", "addlist", "addstickers", "addstyle", "addtheme", "auction", "auth", "boost", "call", "confirmphone", "contact", "giftcode",
    "invoice", "joinchat", "login", "m", "nft", "proxy", "setlanguage", "share", "socks", "web", "a", "k", "z"
]

private func isSubdomainUsername(_ name: String) -> Bool {
    name.utf8.count > 1 && !reservedSubdomains.contains(name.lowercased())
}

private func rewriteTelegramSubdomain(_ url: NSString, normalized: NSString) -> NSString {
    guard url.range(of: ".t.me").location != NSNotFound, var subdomain = URL(string: normalized as String), subdomain.scheme != "tonsite" else {
        return normalized
    }
    if subdomain.scheme == nil, let domain = URL(string: "https://" + subdomain.path) {
        subdomain = domain
    }
    guard let host = subdomain.host else { return normalized }
    let parts = host.components(separatedBy: ".")
    guard parts.count == 3, parts[1] == "t", parts[2] == "me" else { return normalized }
    let isMainSite = parts[0].lowercased() == "www"
    guard isMainSite || isSubdomainUsername(parts[0]) else { return normalized }
    var rewritten = isMainSite ? "https://t.me" : "https://t.me/\(parts[0])"
    for (needle, prefix) in [(host + "/?", "?"), (host + "/", "/"), (host + "?", "?")] {
        let range = url.range(of: needle)
        if range.location != NSNotFound {
            rewritten += prefix + url.substring(with: NSMakeRange(NSMaxRange(range), url.length - NSMaxRange(range)))
            break
        }
    }
    return rewritten.nsstring
}

private func parseTonSite(_ initialURL: URL?, urlString: String, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    guard options.hasContext, var u = initialURL else { return nil }
    if u.scheme == "tonsite" { return .tonsite(link: urlString) }
    if u.scheme == nil, let domain = URL(string: "https://" + u.absoluteString) { u = domain }
    guard let host = urlWithoutScheme(from: u)?.host,
          host.components(separatedBy: ".").last == "ton",
          urlString != "tg://ton" else {
        return nil
    }
    var components = URLComponents(url: u, resolvingAgainstBaseURL: false)
    components?.scheme = "tonsite"
    return components?.url.map { .tonsite(link: $0.absoluteString) }
}

private func parseWebProxy(_ link: String, options: InAppLinkParsingOptions) -> ProxyServerSettings? {
    guard options.hasContext, options.hasApplyProxy else { return nil }
    let string = String(link.prefix { $0 != "#" }), parts = string.components(separatedBy: "?")
    let name = parts[0].hasSuffix("/") ? String(parts[0].dropLast()) : parts[0]
    guard name == "socks" || name == "proxy" else { return nil }
    if let settings = parseProxySettings(urlVars(with: string).0, mtp: name == "proxy", escapeCredentials: name == "socks") { return settings }
    guard parts[0] == "proxy", parts.count == 2 else { return nil }
    let vars = urlVars(with: parts[1]).0
    return parseProxySettings(vars, mtp: false) ?? parseProxySettings(vars, mtp: true)
}

private let namedLinks: [(String, String) -> ParsedInAppLink] = [
    ParsedInAppLink.theme, ParsedInAppLink.invoice, ParsedInAppLink.folder, ParsedInAppLink.gift, ParsedInAppLink.businessLink, ParsedInAppLink.nft,
    ParsedInAppLink.joinCall, ParsedInAppLink.auction, ParsedInAppLink.addStyle, ParsedInAppLink.joinchat, ParsedInAppLink.applyLocalization,
    ParsedInAppLink.loginCode, ParsedInAppLink.oauth, ParsedInAppLink.boost, ParsedInAppLink.unsupportedScheme
]

private func parseTelegramLink(_ link: String, webPath: String? = nil, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    let flags = (options.hasContext ? 1 : 0) | (options.hasOpenInfo ? 2 : 0) | (options.messageId != nil ? 4 : 0)
    let id = UInt64(flags | (webPath.map { $0.utf8.count + 1 } ?? 0) << 8)
    var fields = LinkFields(telegram_link_parts(id, Array(link.utf8), link.utf8.count))
    guard let kind: Int = fields.maybeNumber() else { return nil }
    switch kind {
    case 1: return .external(link: link, fields.flag())
    case 2: return namedLinks[fields.number()](link, fields.text())
    case 3: return .followResolvedName(link: link, username: fields.text(), postId: fields.maybeNumber(), forceProfile: fields.flag(), action: fields.action(messageId: options.messageId))
    case 4: return .comments(link: link, username: fields.text(), threadId: fields.number(), commentId: fields.maybeNumber())
    case 5: return .topic(link: link, username: fields.text(), threadId: fields.number(), commentId: fields.maybeNumber())
    case 6: return .inviteBotToGroup(link: link, username: fields.text(), action: fields.action(messageId: nil), rights: fields.maybeText(), isChannel: fields.flag())
    case 7: return .shareUrl(link: link, fields.text(), fields.maybeText())
    case 8: return .stickerPack(link: link, fields.flag() ? .emoji(fields.text()) : .stickers(fields.text()), peerId: webPath == nil ? nil : options.peerId)
    case 9: return .confirmPhone(link: link, phone: fields.text(), hash: fields.text())
    case 10:
        let isMtp = fields.flag()
        guard options.hasApplyProxy, let settings = parseProxySettings(urlVars(with: fields.text()).0, mtp: isMtp) else { return .nothing }
        return .socks(link: link, settings)
    case 11:
        var legacyOptions = options
        legacyOptions.messageId = nil
        return parseInAppLink(link.replacingOccurrences(of: "tg://resolve", with: "tg://passport").nsstring, options: legacyOptions)
    case 12: return .requestSecureId(link: link, value: fields.passport())
    case 13: return .wallpaper(link: link, preview: fields.wallpaper())
    case 14: return .sendGrams(link: link, data: fields.sendGrams())
    case 15: return .settings(link: link, section: InAppSettingsSection(rawValue: fields.text()) ?? .general)
    case 16: return .premiumOffer(link: link, ref: fields.maybeText())
    case 17: return .restorePurchase(link: link)
    case 18: return .multigift(link: link)
    case 19: return .starsInfo(link: link, isTon: fields.flag())
    case 20: return .dictator(link: link)
    case 21: return .story(link: link, username: fields.text(), storyId: fields.number(), messageId: options.messageId)
    case 22: return .starsTopup(link: link, amount: fields.number(), purpose: fields.text())
    case 23: return .giftMarket(link: link, parameters: urlVars(with: fields.text()).0)
    case 24: return .createBot(link: link, managerUsername: fields.text(), botUsername: fields.text(), title: fields.maybeText())
    case 25: return .noPaidMessagesToken(link: link, username: fields.text(), token: fields.text())
    case 26:
        let id = EnginePeer.Id.Id._internalFromInt64Value(fields.number())
        let peerId = EnginePeer.Id(namespace: fields.flag() ? Namespaces.Peer.CloudGroup : Namespaces.Peer.CloudUser, id: id)
        return .peer(link: link, peerId: peerId, messageId: fields.maybeNumber(), openChat: fields.flag())
    default: return .nothing
    }
}

public func parseInAppLink(_ url: NSString, options: InAppLinkParsingOptions = InAppLinkParsingOptions()) -> ParsedInAppLink {
    let url = lowercaseTelegramHost(completeTelegramScheme(normalizeURLScheme(url)))
    let value = rewriteTelegramSubdomain(url, normalized: url)
    let urlString = value as String

    let components = URLComponents(string: urlString.contains("://") ? urlString : "https://" + urlString)
    if let components, let botInvite = parseBotInviteLink(urlString, components: components, hasContext: options.hasContext, hasOpenInfo: options.hasOpenInfo, confirm: options.confirm) {
        return botInvite
    }
    if let components, let contact = parseContactTokenLink(components) {
        guard options.hasOpenInfo, options.hasContext else {
            return urlString.lowercased().hasPrefix("tg://") ? .nothing : .external(link: urlString, options.confirm)
        }
        return .contactToken(link: urlString, token: contact.token, freeToken: contact.freeToken)
    }

    let initialURL = URL(string: urlString)
    if let initialURL, initialURL.scheme == "file" { return .nothing }
    if let initialURL, initialURL.scheme == "ton" {
        if options.hasContext, initialURL.host == "transfer", let data = parseWalletUrl(initialURL) {
            return .tonTransfer(link: urlString, data: data)
        }
        return .nothing
    }
    if options.hasContext, options.hasApplyProxy, let settings = parseWebProxySettingsLink(urlString) {
        return .socks(link: urlString, settings)
    }
    if let tonSite = parseTonSite(initialURL, urlString: urlString, options: options) { return tonSite }
    if let host = initialURL?.host?.lowercased(), options.hasContext, options.urlAuthDomains.contains(host) {
        return .urlAuth(link: urlString)
    }

    if value.range(of: "t.me").location != NSNotFound || value.range(of: "telegram.").location != NSNotFound {
        for domain in telegram_me {
            let range = value.range(of: domain)
            if range.location != NSNotFound && ["", "//", "tg://", "http://", "https://"].contains(value.substring(to: range.location)) {
                let path = value.substring(from: range.location + range.length)
                if let settings = parseWebProxy(path, options: options) { return .socks(link: urlString, settings) }
                if let parsed = parseTelegramLink(urlString, webPath: path, options: options) { return parsed }
            }
        }
    }

    if value.hasPrefix("@"), options.hasOpenInfo, options.hasContext {
        return .followResolvedName(link: urlString, username: value.substring(from: 1), postId: nil, forceProfile: false, action: nil)
    }
    if value.hasPrefix("/"), options.hasCommand { return .botCommand(urlString) }
    if (value.hasPrefix("#") || value.hasPrefix("$")), options.hasHashtag { return .hashtag(urlString) }
    if value.hasPrefix(telegram_scheme), let parsed = parseTelegramLink(urlString, options: options) { return parsed }

    return .external(link: urlString, options.confirm)
}

public func opensMiniApp(_ url: String) -> Bool {
    switch parseInAppLink(url as NSString, options: .init(hasContext: true, hasOpenInfo: true)) {
    case .followResolvedName(_, _, _, _, .makeWebview?), .followResolvedName(_, _, _, _, .attachBot?): return true
    default: return false
    }
}
