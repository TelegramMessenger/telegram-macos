import Foundation
import TelegramCore
import NetworkPrimitives
import Strings
import TelegramRust

public let telegram_me: [String] = telegramWebHosts.map { $0 + "/" }
let telegram_scheme: String = "tg://"

public let privateTelegramPeerPrefix = "_private_"
public let legacyPassportUsername = "telegrampassport"

func parseProxySettings(_ vars: [String: String], mtp: Bool, escapeCredentials: Bool = false) -> ProxyServerSettings? {
    guard let rawServer = vars["server"], let rawPort = vars["port"], let port = Int32(rawPort) else { return nil }
    let server = escape(with: rawServer)
    if mtp {
        guard let rawSecret = vars["secret"], let secret = MTProxySecret.parse(rawSecret)?.serialize() else { return nil }
        return ProxyServerSettings(host: server, port: port, connection: .mtp(secret: secret))
    }
    let user = vars["user"].map { escapeCredentials ? escape(with: $0) : $0 }
    let pass = vars["pass"].map { escapeCredentials ? escape(with: $0) : $0 }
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

private extension InAppLinkParsingOptions {
    var flags: Int { (hasContext ? 1 : 0) | (hasOpenInfo ? 2 : 0) | (messageId != nil ? 4 : 0) }
}

private func ask(_ question: Int, _ parts: [String?], _ options: InAppLinkParsingOptions) -> LinkFields {
    var input: [UInt8] = []
    for part in parts.map({ $0.map { Array($0.utf8) } }) {
        input.append(littleEndian: part.map { UInt32($0.count) } ?? .max)
        input += part ?? []
    }
    return LinkFields(telegram_link_parts(UInt64(options.flags | question), input, input.count))
}

private func parseTonSite(_ initialURL: URL?, urlString: String, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    guard options.hasContext, var u = initialURL else { return nil }
    if u.scheme == "tonsite" { return .tonsite(link: urlString) }
    if u.scheme == nil, let domain = URL(string: "https://" + u.absoluteString) { u = domain }
    guard var components = URLComponents(url: u, resolvingAgainstBaseURL: false),
          components.host?.components(separatedBy: ".").last?.lowercased() == "ton",
          urlString.lowercased() != "tg://ton" else {
        return nil
    }
    components.scheme = "tonsite"
    return components.url.map { .tonsite(link: $0.absoluteString) }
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

private func parseTelegramLink(_ link: String, webPath: Int? = nil, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    let id = UInt64(options.flags | (webPath.map { $0 + 1 } ?? 0) << 8)
    return readLink(link, LinkFields(telegram_link_parts(id, Array(link.utf8), link.utf8.count)), isWeb: webPath != nil, options: options)
}

private func readLink(_ link: String, _ answer: LinkFields, isWeb: Bool = false, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    var fields = answer
    guard let kind: Int = fields.maybeNumber() else { return nil }
    switch kind {
    case 1: return .external(link: link, fields.flag())
    case 2: return namedLinks[fields.number()](link, fields.text())
    case 3: return .followResolvedName(link: link, username: fields.text(), postId: fields.maybeNumber(), forceProfile: fields.flag(), action: fields.action(messageId: options.messageId))
    case 4: return .comments(link: link, username: fields.text(), threadId: fields.number(), commentId: fields.maybeNumber())
    case 5: return .topic(link: link, username: fields.text(), threadId: fields.number(), commentId: fields.maybeNumber())
    case 6: return .inviteBotToGroup(link: link, username: fields.text(), action: fields.action(messageId: nil), rights: fields.maybeText(), isChannel: fields.flag())
    case 7: return .shareUrl(link: link, fields.text(), fields.maybeText())
    case 8: return .stickerPack(link: link, fields.flag() ? .emoji(fields.text()) : .stickers(fields.text()), peerId: isWeb ? options.peerId : nil)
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
    case 27: return .botInvite(link: link, username: fields.text())
    case 28: return .contactToken(link: link, token: fields.text(), freeToken: fields.maybeText())
    default: return .nothing
    }
}

public func parseInAppLink(_ url: NSString, options: InAppLinkParsingOptions = InAppLinkParsingOptions()) -> ParsedInAppLink {
    var address = ask(16, [url as String], options), urlString = address.text()
    if address.flag(), let url = URL(string: urlString), url.scheme != "tonsite" {
        let site = url.scheme == nil ? URL(string: "https://" + url.path) ?? url : url
        address = ask(32, [urlString, site.host, url.scheme], options)
        urlString = address.text()
        _ = address.flag()
    }
    let webPath: Int? = address.maybeNumber()
    if let components = URLComponents(string: urlString.contains("://") ? urlString : "https://" + urlString) {
        let isBare = components.user == nil && components.password == nil && components.port == nil
        let items = components.queryItems?.flatMap { [$0.name, $0.value] } ?? []
        let named = ask(options.confirm ? 192 : 64, [components.scheme, components.host, components.path, isBare ? "" : nil] + items, options)
        if let link = readLink(urlString, named, options: options) { return link }
    }

    let initialURL = URL(string: urlString)
    if let initialURL, initialURL.scheme == "file" { return .nothing }
    if let initialURL, initialURL.scheme == "ton" {
        if options.hasContext, let data = parseWalletUrl(initialURL) {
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

    if let webPath {
        if let settings = parseWebProxy(String(decoding: urlString.utf8.suffix(webPath), as: UTF8.self), options: options) { return .socks(link: urlString, settings) }
        if let parsed = parseTelegramLink(urlString, webPath: webPath, options: options) { return parsed }
    }

    let value = urlString as NSString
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
