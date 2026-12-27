import Foundation
import Postbox
import TelegramCore
import NetworkPrimitives
import Strings

private func parseDuration(_ durationStr: String) -> Int32? {
    guard durationStr.first?.isNumber == true else { return nil }
    if let seconds = Int32(durationStr) { return seconds }
    let pattern = #"\A(?:(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?|(\d+):(\d{1,2}))\z"#
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: durationStr, range: NSRange(durationStr.startIndex..., in: durationStr)) else {
        return nil
    }
    func part(_ index: Int) -> Int? {
        let nsRange = match.range(at: index)
        guard nsRange.location != NSNotFound, let range = Range(nsRange, in: durationStr) else { return 0 }
        return Int32(durationStr[range]).map(Int.init)
    }
    guard let hours = part(1), let minutes = part(2), let seconds = part(3), let clockMinutes = part(4), let clockSeconds = part(5) else { return nil }
    return Int32(exactly: hours * 3600 + (minutes + clockMinutes) * 60 + seconds + clockSeconds)
}

private extension String {
    var linkIntValue: Int32 {
        let isBlank = { (value: Unicode.Scalar) in [9, 10, 11, 12, 13, 32, 0x85, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000].contains(value.value) || (0x2000 ... 0x200B).contains(value.value) }
        var rest = unicodeScalars.drop(while: isBlank)
        let isNegative = rest.first == "-"
        if isNegative || rest.first == "+" { rest = rest.dropFirst().drop(while: isBlank) }
        let digits = rest.prefix { ("0" ... "9").contains($0) }
        let value = digits.reduce(Int64(0)) { min($0 * 10 + Int64($1.value - 48), Int64(Int32.max) + 1) }
        return Int32(clamping: isNegative ? -value : value)
    }
}

private func schemeMediaAction(post: Int32?, vars: [String: String]) -> ParsedChatLinkAction? {
    guard let post, post > 0 else { return nil }
    return parsePollOption(vars["option"]).map(ParsedChatLinkAction.pollOption) ?? vars["t"].flatMap(parseDuration).map(ParsedChatLinkAction.openMedia)
}

public let telegram_me: [String] = telegramWebHosts.map { $0 + "/" }
let telegram_scheme: String = "tg://"

let keyURLUsername = "domain"
let keyURLSecret = "secret"
let keyURLHost = "server"
let keyURLPort = "port"
let keyURLUser = "user"
let keyURLPass = "pass"

public let privateTelegramPeerPrefix = "_private_"
public let legacyPassportUsername = "telegrampassport"

private let largestLinkedPeerId: Int64 = 1 << 52
private let validWallpaperRotations: Set<Int32> = [0, 45, 90, 135, 180, 225, 270, 315]
private let voiceChatKeys: Set<String> = ["voicechat", "videochat", "livestream"]

private func dropPrefix(_ string: String, _ prefix: String) -> String? {
    string.hasPrefix(prefix) ? String(string.dropFirst(prefix.count)) : nil
}

private func linkedNumber(_ text: String?) -> Int64? {
    guard let text, text.count <= 16, text.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int64(text), value > 0 else { return nil }
    return value
}

private func linkedPeerId(_ text: String?, namespace: PeerId.Namespace) -> PeerId? {
    guard let value = linkedNumber(text), value < largestLinkedPeerId else { return nil }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(value))
}

private func parsePeerByIdLink(_ link: String, opensChat: Bool, vars: [String: String]) -> ParsedInAppLink? {
    guard opensChat else {
        return linkedPeerId(vars["id"], namespace: Namespaces.Peer.CloudUser).map {
            .peer(link: link, peerId: $0, messageId: nil, openChat: false)
        }
    }
    let user = vars["user_id"], group = vars["chat_id"]
    guard (user == nil) != (group == nil),
          let peerId = user != nil ? linkedPeerId(user, namespace: Namespaces.Peer.CloudUser) : linkedPeerId(group, namespace: Namespaces.Peer.CloudGroup) else {
        return nil
    }
    guard let message = vars["message_id"] else {
        return .peer(link: link, peerId: peerId, messageId: nil, openChat: true)
    }
    guard let messageId = linkedNumber(message).flatMap({ Int32(exactly: $0) }) else { return nil }
    return .peer(link: link, peerId: peerId, messageId: messageId, openChat: true)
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

private func parseWallpaperRotation(_ raw: String?) -> Int32? {
    guard let raw, let value = Int32(raw), validWallpaperRotations.contains(value) else { return nil }
    return value
}

private func parseWallpaperSettings(_ vars: [String: String], colorSource: String) -> WallpaperSettings {
    WallpaperSettings(
        blur: vars["mode"]?.contains("blur") ?? false,
        motion: false,
        colors: wallpaperLinkColors(colorSource),
        intensity: vars["intensity"].map { Int32($0) } ?? 80,
        rotation: parseWallpaperRotation(vars["rotation"])
    )
}

private func parsePollOption(_ raw: String?) -> Data? {
    guard let raw else { return nil }
    let value = raw.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    return Data(base64Encoded: value.padding(toLength: ((value.count + 3) / 4) * 4, withPad: "=", startingAt: 0))
}

private func parseShareUrl(link: String, vars: [String: String], options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    guard options.hasContext, let url = vars["url"] else { return nil }
    return .shareUrl(link: link, url, vars["text"])
}

private func draftAction(_ value: String) -> ParsedChatLinkAction {
    let text = escape(with: value, addPercent: false)
    return .inputText(text: text.hasPrefix("@") ? " " + text : text, behavior: .automatic)
}

private func splitPlusList(_ raw: String?) -> [String]? {
    raw?.split(separator: "+").map(String.init)
}

private func parseQueryChatAction(
    vars: [String: String],
    emptyVars: Set<String>,
    username: String,
    urlString: String,
    options: InAppLinkParsingOptions,
    inviteBehavior: ChatInitialActionBehavior,
    isResolve: Bool
) -> (invite: ParsedInAppLink?, action: ParsedChatLinkAction?) {
    if !isResolve && (emptyVars.contains("startchannel") || emptyVars.contains("startgroup")),
       options.hasOpenInfo, options.hasContext {
        return (.inviteBotToGroup(link: urlString, username: username, action: nil, rights: vars["admin"], isChannel: emptyVars.contains("startchannel")), nil)
    }

    var action: ParsedChatLinkAction? = nil
    let keysByPriority = ["album", "collection", "startapp", "start", "startgroup", "startchannel", "voicechat", "videochat", "livestream", "attach", "appname", "text"]
    loop: for key in keysByPriority {
        guard let value = vars[key] else { continue }
        switch key {
        case "startapp" where isResolve:
            action = .makeWebview(appname: "", command: value)
        case "start":
            action = .start(parameter: escape(with: value, addPercent: false), behavior: .none)
            break loop
        case "startgroup", "startchannel":
            if options.hasContext && (isResolve || options.hasOpenInfo) {
                return (.inviteBotToGroup(link: urlString, username: username, action: .start(parameter: value, behavior: inviteBehavior), rights: vars["admin"], isChannel: key == "startchannel"), nil)
            }
            if !isResolve { break loop }
        case "voicechat", "videochat", "livestream":
            action = .joinVoiceChat(value)
            break loop
        case "attach":
            action = .attachBot(value, vars["startattach"], splitPlusList(vars["attach"]) ?? splitPlusList(vars["choose"]))
            break loop
        case "appname" where isResolve:
            action = .makeWebview(appname: value, command: vars["startapp"])
            break loop
        case "text" where action == nil:
            if !value.isEmpty {
                action = draftAction(value)
            }
            if isResolve { break loop }
        case "album":
            if let album = vars["album"]?.linkIntValue {
                action = .album(album: album, mode: .stories)
            }
        case "collection":
            if let collection = vars["collection"]?.linkIntValue {
                action = .album(album: collection, mode: .gifts)
            }
        default:
            break
        }
    }

    if isResolve && (emptyVars.contains("startchannel") || emptyVars.contains("startgroup")), options.hasContext {
        return (.inviteBotToGroup(link: urlString, username: username, action: nil, rights: vars["admin"], isChannel: emptyVars.contains("startchannel")), nil)
    }
    return (nil, action)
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

private func addressWithoutFragment(_ address: String) -> String {
    let query = address.firstIndex(of: "?") ?? address.startIndex
    return address[query...].firstIndex(of: "#").map { String(address[..<$0]) } ?? address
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

private let slugRoutes: [(command: String, web: String, externalFallback: Bool, build: (String, String) -> ParsedInAppLink)] = [
    ("addtheme", "addtheme", true, ParsedInAppLink.theme),
    ("invoice", "invoice", true, ParsedInAppLink.invoice),
    ("addlist", "addlist", true, ParsedInAppLink.folder),
    ("giftcode", "giftcode", false, ParsedInAppLink.gift),
    ("message", "m", false, ParsedInAppLink.businessLink),
    ("nft", "nft", false, ParsedInAppLink.nft),
    ("call", "call", false, ParsedInAppLink.joinCall),
    ("stargift_auction", "auction", false, ParsedInAppLink.auction),
    ("addstyle", "addstyle", false, ParsedInAppLink.addStyle)
]

private let webSlugRoutes = Dictionary(uniqueKeysWithValues: slugRoutes.map { ($0.web, $0) })
private let webCommandsWithoutQuery = Set(webSlugRoutes.keys).union(["joinchat", "addstickers", "addemoji", "setlanguage", "boost", "login"])

private func parseWebAction(_ link: String, urlString: String, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    var string = link
    if webCommandsWithoutQuery.contains(String(link.prefix { $0 != "/" })) {
        string = String(link.prefix { $0 != "?" })
        if string.hasSuffix("/"), string.dropLast().contains("/") { string.removeLast() }
    }
    if options.hasContext, isSendGramsStakingPath(string) {
        return .sendGrams(link: urlString, data: .staking)
    }
    if options.hasContext, isSendGramsWebPath(string) {
        return .sendGrams(link: urlString, data: parseSendGramsLink(urlVars(with: string).0))
    }
    if let slash = string.firstIndex(of: "/"), let route = webSlugRoutes[String(string[..<slash])] {
        let slug = string[string.index(after: slash)...]
        guard options.hasContext, !slug.contains("/") else {
            return route.externalFallback ? .external(link: urlString, false) : nil
        }
        return route.build(urlString, String(slug))
    }
    if let value = dropPrefix(string, "joinchat/") {
        return options.hasOpenInfo && options.hasContext ? .joinchat(link: urlString, value) : nil
    }
    if let value = dropPrefix(string, "addstickers/") {
        return options.hasContext ? .stickerPack(link: urlString, .stickers(value), peerId: options.peerId) : nil
    }
    if let value = dropPrefix(string, "addemoji/") {
        return options.hasContext ? .stickerPack(link: urlString, .emoji(value), peerId: options.peerId) : nil
    }
    if let value = dropPrefix(string, "setlanguage/") {
        return options.hasContext && !value.isEmpty ? .applyLocalization(link: urlString, value: value) : nil
    }
    if let code = dropPrefix(string, "login/"), !code.isEmpty, !code.contains("/") {
        return .loginCode(link: urlString, code: code)
    }
    if let value = dropPrefix(string, "bg/") {
        guard !value.isEmpty, options.hasContext else { return .external(link: urlString, false) }
        let component = String(value.prefix { $0 != "?" && $0 != "/" })
        let vars = urlVars(with: value).0
        let settings = parseWallpaperSettings(vars, colorSource: vars["bg_color"].flatMap { $0.isEmpty ? nil : $0 } ?? component)
        let slug = (component.contains("~") || component.length < 27) ? "" : component
        let preview: ParsedWallpaperLink = !settings.colors.isEmpty && slug.isEmpty ? .gradient(nil, settings.colors, settings) : .slug(slug, settings)
        return .wallpaper(link: urlString, preview: preview)
    }
    if let value = dropPrefix(string, "newbot/") {
        let pathParts = value.components(separatedBy: "?")[0].components(separatedBy: "/")
        guard let manager = pathParts.first, !manager.isEmpty, options.hasContext else { return nil }
        return .createBot(link: urlString, managerUsername: manager, botUsername: pathParts.count >= 2 ? pathParts[1] : "", title: urlVars(with: value).0["name"]?.replacingOccurrences(of: "+", with: " "))
    }
    let path = string.prefix { $0 != "?" }
    let command = path.hasSuffix("/") ? path.dropLast() : path
    if command == "confirmphone" {
        let vars = urlVars(with: string).0
        if options.hasContext, let phone = vars["phone"], let hash = vars["hash"] {
            return .confirmPhone(link: urlString, phone: phone, hash: hash)
        }
    } else if command == "socks" || command == "proxy" {
        let isMtp = command == "proxy"
        if options.hasContext, options.hasApplyProxy, let settings = parseProxySettings(urlVars(with: string).0, mtp: isMtp, escapeCredentials: !isMtp) {
            return .socks(link: urlString, settings)
        }
    } else if string == "boost" || string.hasPrefix("boost/") || string.hasPrefix("boost?"), options.hasContext {
        let data = string.components(separatedBy: "/")
        if data.count == 2, data[0] == "boost" { return .boost(link: urlString, username: data[1]) }
        if let priv = urlVars(with: string).0["c"] { return .boost(link: urlString, username: "\(privateTelegramPeerPrefix)\(priv)") }
    }
    return nil
}

private func parseWebSingleSegment(username: String, vars: [String: String], flags: Set<String>, urlString: String, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    let parsed = parseQueryChatAction(vars: vars, emptyVars: flags, username: username, urlString: urlString, options: options, inviteBehavior: .automatic, isResolve: false)
    if let invite = parsed.invite { return invite }
    var action = parsed.action
    if action == nil, !flags.isDisjoint(with: voiceChatKeys) { action = .joinVoiceChat(nil) }
    if flags.contains("startapp") { action = .makeWebview(appname: "", command: nil) }
    if action == nil, let messageId = options.messageId { action = .source(messageId, nil) }

    guard options.hasOpenInfo else { return nil }
    if username == "iv" || username.isEmpty { return .external(link: urlString, username.isEmpty) }
    guard options.hasContext else { return nil }
    if username.hasPrefix("$") { return .invoice(link: urlString, slug: String(username.dropFirst())) }

    let noPaidToken = vars["free"] ?? ""
    let phone = username.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
    if "+\(phone)" == username {
        return !noPaidToken.isEmpty
            ? .noPaidMessagesToken(link: urlString, username: phone, token: noPaidToken)
            : .followResolvedName(link: urlString, username: phone, postId: nil, forceProfile: flags.contains("profile"), action: action)
    }
    for joinKey in ["+", "%20"] where username.hasPrefix(joinKey) && username.length > joinKey.length {
        return .joinchat(link: urlString, username.nsstring.substring(from: joinKey.length))
    }

    if let startapp = vars["startapp"] {
        action = .makeWebview(appname: "", command: startapp)
    } else if vars["attach"] == nil, vars["startattach"] != nil || flags.contains("startattach") {
        action = .attachBot(username, vars["startattach"], splitPlusList(vars["choose"]))
    } else if flags.contains("direct") {
        action = .direct
    }

    if flags.contains("boost") { return .boost(link: urlString, username: username) }
    if let storyId = vars["story"]?.linkIntValue { return .story(link: urlString, username: username, storyId: storyId, messageId: options.messageId) }
    if let topicId = vars["topic"]?.linkIntValue { return .topic(link: urlString, username: username, threadId: topicId, commentId: nil) }
    if !noPaidToken.isEmpty { return .noPaidMessagesToken(link: urlString, username: username, token: noPaidToken) }
    return .followResolvedName(link: urlString, username: username, postId: nil, forceProfile: flags.contains("profile"), action: action)
}

private func parseWebMultiSegment(_ parts: [String], params: [String: String], flags: Set<String>, urlString: String, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    guard parts.count >= 2 else { return nil }
    let name = parts[0]

    if name == "c" {
        guard options.hasContext else { return nil }
        let lastIndex = parts.count - 1
        let post = lastIndex == 1 || parts[lastIndex].isEmpty ? nil : Int32(parts[lastIndex])
        let username = parts[1]
        let privateName = "\(privateTelegramPeerPrefix)\(username)"
        if let comment = params["comment"]?.linkIntValue, let post { return .comments(link: urlString, username: privateName, threadId: post, commentId: comment) }
        if let thread = params["thread"]?.linkIntValue, let post { return .comments(link: urlString, username: privateName, threadId: thread, commentId: post) }
        if let topic = params["topic"]?.linkIntValue { return .topic(link: urlString, username: privateName, threadId: topic, commentId: post) }
        if parts.count == 4, let threadId = Int32(parts[2]) { return .topic(link: urlString, username: privateName, threadId: threadId, commentId: post) }
        if flags.contains("boost") { return .boost(link: urlString, username: privateName) }
        let action: ParsedChatLinkAction? = parsePollOption(params["option"]).map(ParsedChatLinkAction.pollOption) ?? params["t"].flatMap(parseDuration).map(ParsedChatLinkAction.openMedia)
        return .followResolvedName(link: urlString, username: privateName, postId: post, forceProfile: false, action: action)
    }

    if name == "s" { return .external(link: urlString, false) }
    if name == "addtheme" { return options.hasContext ? .theme(link: urlString, name: parts[1]) : nil }
    guard options.hasContext else { return nil }

    let postText = parts[parts.count - 1]
    let post = postText.isEmpty ? nil : Int32(postText)

    var action: ParsedChatLinkAction? = params["t"].flatMap(parseDuration).map(ParsedChatLinkAction.openMedia)
    if params["t"] == nil, (parts.count == 2 && post == nil) || (parts.count == 3 && params["startapp"] != nil) {
        let appname = parts[1]
        if !appname.isEmpty { action = .makeWebview(appname: appname, command: params["startapp"]) }
    }
    if let optionData = parsePollOption(params["option"]) { action = .pollOption(optionData) }
    if action == nil, let messageId = options.messageId { action = .source(messageId, nil) }

    if parts.count == 3, let number = post {
        if parts[1] == "a" { return .followResolvedName(link: urlString, username: name, postId: nil, forceProfile: false, action: .album(album: number, mode: .stories)) }
        if parts[1] == "c" { return .followResolvedName(link: urlString, username: name, postId: nil, forceProfile: false, action: .album(album: number, mode: .gifts)) }
        if parts[1] == "s" { return .story(link: urlString, username: name, storyId: number, messageId: options.messageId) }
    }
    if let comment = params["comment"]?.linkIntValue, let post { return .comments(link: urlString, username: name, threadId: post, commentId: comment) }
    if let thread = params["thread"]?.linkIntValue, let post { return .comments(link: urlString, username: name, threadId: thread, commentId: post) }
    if let topic = params["topic"]?.linkIntValue { return .topic(link: urlString, username: name, threadId: topic, commentId: post) }
    if parts.count == 3, let threadId = Int32(parts[1]) { return .topic(link: urlString, username: name, threadId: threadId, commentId: post) }
    return .followResolvedName(link: urlString, username: name, postId: post, forceProfile: parts.dropFirst().contains("profile"), action: action)
}

private func parseTelegramWebLink(_ link: String, urlString: String, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    let string = String(link.prefix { $0 != "#" })
    if let result = parseWebAction(string, urlString: urlString, options: options) { return result }
    let userAndVariables = string.components(separatedBy: "?")
    if userAndVariables[0] == "proxy", userAndVariables.count == 2, options.hasContext, options.hasApplyProxy {
        let vars = urlVars(with: userAndVariables[1]).0
        if let settings = parseProxySettings(vars, mtp: false) ?? parseProxySettings(vars, mtp: true) {
            return .socks(link: urlString, settings)
        }
    }
    let queryStart = string.firstIndex(of: "?")
    let (vars, flags) = queryStart.map { urlVars(with: String(string[$0...])) } ?? ([:], [])
    var parts = String(string[..<(queryStart ?? string.endIndex)]).components(separatedBy: "/")
    if (parts[0] == "share" && (queryStart != nil || parts.count > 1)) || parts.starts(with: ["msg", "url"]) {
        guard options.hasOpenInfo else { return nil }
        return parseShareUrl(link: urlString, vars: urlVars(with: urlString, formEncoded: true).0, options: options) ?? .external(link: urlString, false)
    }
    if parts.count > 1, parts[parts.count - 1].isEmpty { parts.removeLast() }
    if parts.count == 1 {
        return parseWebSingleSegment(username: parts[0], vars: vars, flags: flags, urlString: urlString, options: options)
    }
    return options.hasOpenInfo ? parseWebMultiSegment(parts, params: vars, flags: flags, urlString: urlString, options: options) : nil
}

private func parseSchemeResolve(_ vars: [String: String], emptyVars: Set<String>, urlString: String, external: NSString, options: InAppLinkParsingOptions) -> ParsedInAppLink? {
    if let token = vars["free"], !token.isEmpty, options.hasOpenInfo, options.hasContext,
       let target = vars[keyURLUsername] ?? vars["username"] ?? vars["phone"].map({ String($0.drop { $0 == "+" }) }) {
        return .noPaidMessagesToken(link: urlString, username: target, token: token)
    }
    guard options.hasOpenInfo else { return nil }
    guard let username = vars[keyURLUsername] else {
        let attach = vars["attach"].map { ParsedChatLinkAction.attachBot($0, vars["startattach"], splitPlusList($0)) }
        let draft = vars["text"].flatMap { $0.isEmpty ? nil : draftAction($0) }
        return vars["phone"].map { String($0.drop { $0 == "+" }) }.flatMap { options.hasContext ? .followResolvedName(link: urlString, username: $0, postId: nil, forceProfile: emptyVars.contains("profile"), action: attach ?? draft) : nil }
    }

    let parsed = parseQueryChatAction(vars: vars, emptyVars: emptyVars, username: username, urlString: urlString, options: options, inviteBehavior: .none, isResolve: true)
    if let invite = parsed.invite { return invite }
    var action = parsed.action
    if action == nil {
        if emptyVars.contains("startapp") {
            action = .makeWebview(appname: "", command: nil)
        } else if !emptyVars.isDisjoint(with: voiceChatKeys) {
            action = .joinVoiceChat(nil)
        } else if vars["startattach"] != nil || vars["attach"] != nil || emptyVars.contains("startattach") {
            action = .attachBot(username, vars["startattach"], splitPlusList(vars["attach"]) ?? splitPlusList(vars["choose"]))
        } else if emptyVars.contains("direct") {
            action = .direct
        }
    }

    if username == legacyPassportUsername {
        var legacyOptions = options
        legacyOptions.messageId = nil
        return parseInAppLink(external.replacingOccurrences(of: "tg://resolve", with: "tg://passport").nsstring, options: legacyOptions)
    }
    guard options.hasContext else { return nil }
    if username == "oauth", let token = vars["startapp"] { return .oauth(link: urlString, token: token) }
    if username == "addtheme" { return .theme(link: urlString, name: "") }

    if emptyVars.contains("boost") { return .boost(link: urlString, username: username) }
    let post = vars["post"]?.linkIntValue, comment = vars["comment"]?.linkIntValue
    if let comment, let post { return .comments(link: urlString, username: username, threadId: post, commentId: comment) }
    if let thread = vars["thread"]?.linkIntValue, let post { return .comments(link: urlString, username: username, threadId: thread, commentId: post) }
    if let topic = vars["topic"]?.linkIntValue, let comment { return .comments(link: urlString, username: username, threadId: topic, commentId: comment) }
    if let topic = vars["topic"]?.linkIntValue { return .topic(link: urlString, username: username, threadId: topic, commentId: post) }
    if let story = vars["story"]?.linkIntValue { return .story(link: urlString, username: username, storyId: story, messageId: options.messageId) }
    if action == nil { action = schemeMediaAction(post: post, vars: vars) }
    return .followResolvedName(link: urlString, username: username, postId: post, forceProfile: emptyVars.contains("profile"), action: action)
}

private struct SchemeLink {
    let action: String
    let url: String
    let options: InAppLinkParsingOptions
    let vars: [String: String]
    let flags: Set<String>

    typealias Handler = (SchemeLink) -> ParsedInAppLink?

    private static let routes: [String: Handler] = {
        var table: [String: Handler] = [
            "resolve": { parseSchemeResolve($0.vars, emptyVars: $0.flags, urlString: $0.url, external: $0.url as NSString, options: $0.options) },
            "msg_url": { parseShareUrl(link: $0.url, vars: $0.vars, options: $0.options) },
            "join": { link in link.options.hasOpenInfo ? link.vars["invite"].map { .joinchat(link: link.url, $0) } : nil },
            "addstickers": { link in link.vars["set"].map { .stickerPack(link: link.url, .stickers($0), peerId: nil) } },
            "addemoji": { link in link.vars["set"].map { .stickerPack(link: link.url, .emoji($0), peerId: nil) } },
            "confirmphone": { link in
                guard let phone = link.vars["phone"], let hash = link.vars["hash"] else { return nil }
                return .confirmPhone(link: link.url, phone: phone, hash: hash)
            },
            "socks": { $0.proxy(mtp: false) },
            "proxy": { $0.proxy(mtp: true) },
            "webproxy": { _ in nil },
            "passport": { $0.passport() },
            "setlanguage": { link in link.vars["lang"].map { .applyLocalization(link: link.url, value: $0) } },
            "bg": { $0.wallpaper() },
            "privatepost": { $0.privatePost() },
            "settings": { link in
                let path = link.action.prefix { $0 != "?" }
                guard path == "settings" || path.hasPrefix("settings/") else { return nil }
                return .settings(link: link.url, section: InAppSettingsSection(rawValue: String(path.dropFirst("settings/".count))) ?? .general)
            },
            "premium_offer": { .premiumOffer(link: $0.url, ref: $0.vars["ref"]) },
            "restore_purchases": { .restorePurchase(link: $0.url) },
            "premium_multigift": { .multigift(link: $0.url) },
            "stars": { .starsInfo(link: $0.url, isTon: false) },
            "ton": { .starsInfo(link: $0.url, isTon: true) },
            "grams": { .starsInfo(link: $0.url, isTon: true) },
            "boost": { link in
                let name = link.vars["channel"].map { privateTelegramPeerPrefix + $0 } ?? link.vars[keyURLUsername]
                return name.map { .boost(link: link.url, username: $0) }
            },
            "stars_topup": { link in
                guard let amount = link.vars["balance"].flatMap(Int64.init), let purpose = link.vars["purpose"] else { return nil }
                return .starsTopup(link: link.url, amount: amount, purpose: purpose)
            },
            "oauth": { link in link.vars["token"].map { .oauth(link: link.url, token: $0) } },
            "newbot": { link in
                guard let manager = link.vars["manager"], !manager.isEmpty else { return nil }
                return .createBot(link: link.url, managerUsername: manager, botUsername: link.vars["username"] ?? "", title: link.vars["name"])
            },
            sendGramsPath: { link in
                guard isSendGramsSchemeAction(link.action) else { return nil }
                return .sendGrams(link: link.url, data: isSendGramsStakingPath(link.action) ? .staking : parseSendGramsLink(link.vars))
            }
        ]
        for route in slugRoutes {
            table[route.command] = { link in link.vars["slug"].map { route.build(link.url, $0) } }
        }
        return table
    }()

    private static let prefixes = routes.keys.filter { !["socks", "proxy", "webproxy", "confirmphone"].contains($0) }.sorted { $0.count > $1.count }

    func parse() -> ParsedInAppLink? {
        let command = String(action.prefix { $0 != "?" && $0 != "/" && $0 != "#" })
        switch command {
        case "user", "openmessage":
            guard options.hasOpenInfo else { return .nothing }
            return parsePeerByIdLink(url, opensChat: command == "openmessage", vars: vars) ?? .nothing
        case "companion", "agent", "dictator": return options.hasContext ? .dictator(link: url) : .nothing
        case "gifts": return options.hasContext ? .giftMarket(link: url, parameters: vars) : .nothing
        default: break
        }
        if action.hasPrefix("login") {
            return vars["code"].map { .loginCode(link: url, code: $0) } ?? .nothing
        }
        if let handler = Self.routes[command] ?? Self.prefixes.first(where: { action.hasPrefix($0) }).flatMap({ Self.routes[$0] }) {
            return options.hasContext ? handler(self) ?? .nothing : .nothing
        }
        guard options.hasContext else { return nil }
        let path = action.nsstring
        let end = path.range(of: "?").location
        return .unsupportedScheme(link: url, path: end == NSNotFound ? action : path.substring(to: end))
    }

    private func proxy(mtp: Bool) -> ParsedInAppLink? {
        guard options.hasApplyProxy else { return nil }
        return parseProxySettings(vars, mtp: mtp).map { .socks(link: url, $0) }
    }

    private func passport() -> ParsedInAppLink? {
        guard let rawScope = vars["scope"], let key = vars["public_key"],
              let bot = linkedPeerId(vars["bot_id"], namespace: Namespaces.Peer.CloudUser) else { return nil }
        let scope = escape(with: rawScope, addPercent: false)
        let modern = scope.hasPrefix("{")
        let nonce = escape(with: vars[modern ? "nonce" : "payload"] ?? "", addPercent: false)
        let callback = vars["callback_url"].map { URLComponents(string: $0)?.scheme != nil ? $0 : escape(with: $0, addPercent: false) }
        return .requestSecureId(link: url, value: inAppSecureIdRequest(peerId: bot, scope: scope, callback: callback, publicKey: escape(with: key, addPercent: false), nonce: Data(nonce.utf8), isModern: modern))
    }

    private func wallpaper() -> ParsedInAppLink? {
        if let slug = vars["slug"] {
            return .wallpaper(link: url, preview: .slug(slug, parseWallpaperSettings(vars, colorSource: vars["bg_color"] ?? "")))
        }
        let colors = wallpaperLinkColors(vars["gradient"] ?? vars["color"] ?? vars["bg_color"] ?? "")
        guard !colors.isEmpty else { return nil }
        return .wallpaper(link: url, preview: .gradient(0, colors, WallpaperSettings(rotation: parseWallpaperRotation(vars["rotation"]))))
    }

    private func privatePost() -> ParsedInAppLink? {
        guard options.hasOpenInfo, let channel = vars["channel"] else { return nil }
        let name = privateTelegramPeerPrefix + channel
        let post = vars["post"]?.linkIntValue
        if let comment = vars["comment"]?.linkIntValue, let post { return .comments(link: url, username: name, threadId: post, commentId: comment) }
        if let thread = vars["thread"]?.linkIntValue, let post { return .comments(link: url, username: name, threadId: thread, commentId: post) }
        if let topic = vars["topic"]?.linkIntValue { return .topic(link: url, username: name, threadId: topic, commentId: post) }
        return .followResolvedName(link: url, username: name, postId: post, forceProfile: flags.contains("profile"), action: schemeMediaAction(post: post, vars: vars))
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
                if let parsed = parseTelegramWebLink(value.substring(from: range.location + range.length), urlString: urlString, options: options) {
                    return parsed
                }
            }
        }
    }

    if value.hasPrefix("@"), options.hasOpenInfo, options.hasContext {
        return .followResolvedName(link: urlString, username: value.substring(from: 1), postId: nil, forceProfile: false, action: nil)
    }
    if value.hasPrefix("/"), options.hasCommand { return .botCommand(urlString) }
    if (value.hasPrefix("#") || value.hasPrefix("$")), options.hasHashtag { return .hashtag(urlString) }
    if value.hasPrefix(telegram_scheme) {
        let address = value.substring(from: telegram_scheme.length)
        let isShare = address.hasPrefix("msg_url")
        let keepsFragment = isShare || address.hasPrefix("passport")
        let action = keepsFragment ? address : addressWithoutFragment(address)
        let (vars, flags) = urlVars(with: telegram_scheme + action, formEncoded: isShare)
        let link = SchemeLink(action: action, url: urlString, options: options, vars: vars, flags: flags)
        if let route = link.parse() { return route }
    }

    return .external(link: urlString, options.confirm)
}

public func opensMiniApp(_ url: String) -> Bool {
    switch parseInAppLink(url as NSString, options: .init(hasContext: true, hasOpenInfo: true)) {
    case .followResolvedName(_, _, _, _, .makeWebview?), .followResolvedName(_, _, _, _, .attachBot?): return true
    default: return false
    }
}
