import Foundation
import Postbox
import TelegramCore
import TelegramLinks

enum ClientRoute: Equatable {
    enum Target: Equatable {
        case peer(PeerId)
        case name(String)
        case phone(String)
    }

    enum Action: Equatable {
        case start(String)
        case write(String)
        case profile

        init?(_ action: ParsedChatLinkAction?) {
            switch action {
            case let .start(parameter, _):
                guard (1 ... 64).contains(parameter.utf8.count), parameter.allSatisfy({ isPlain($0) || $0 == "-" }) else { return nil }
                self = .start(parameter)
            case let .inputText(text, _):
                guard let text = ClientRoute.draft(text) else { return nil }
                self = .write(text)
            default: return nil
            }
        }
    }

    case chat(Target, message: Int32?, action: Action? = nil)
    case share(String)
    case invite(String)
    case folder(String)
    case call(String)
    case proxy(ProxyServerSettings)
    case web(URL)
    case unsupported
    case rejected

    private static let hosts: Set<String> = ["t.me", "telegram.me", "telegram.dog"]
    private static let commands: Set<String> = [
        "addemoji", "addlist", "addstickers", "addstyle", "addtheme", "auction", "boost", "botinvite", "call", "confirmphone", "contact", "giftcode", "invoice", "joinchat",
        "login", "newbot", "nft", "proxy", "sendgrams", "setlanguage", "share", "socks", "webproxy",
    ]

    static func isLink(_ text: String) -> Bool { text.contains("://") || text.lowercased().hasPrefix("tg:") }

    init(_ link: String) {
        self = .rejected
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard link.utf8.count <= 4096, !link.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }), let colon = link.firstIndex(of: ":") else { return }
        switch link[..<colon].lowercased() {
        case "tg": self = Self.telegram(normalizedTelegramLinkQuery(link), web: nil)
        case "http", "https":
            guard let url = URL(string: link), let host = url.host?.lowercased(), !host.isEmpty else { return }
            self = Self.hosts.contains(host) || host.hasSuffix(".t.me") ? Self.telegram(link, web: url) : .web(url)
        case "mailto", "tel":
            if let url = URL(string: link) { self = .web(url) }
        default: break
        }
    }

    private static func telegram(_ link: String, web: URL?) -> ClientRoute {
        switch parseInAppLink(link as NSString, options: InAppLinkParsingOptions(hasContext: true, hasOpenInfo: true, hasApplyProxy: true)) {
        case let .followResolvedName(_, name, message, profile, action): return place(name, message, profile ? .profile : Action(action))
        case let .shareUrl(_, url, text): return url.hasPrefix("@") ? .rejected : draft([url, text ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")).map(ClientRoute.share) ?? .rejected
        case let .comments(_, name, thread, _): return place(name, thread)
        case let .topic(_, name, topic, message): return place(name, message ?? topic)
        case let .peer(_, id, message, _): return .chat(.peer(id), message: message)
        case let .joinchat(_, hash): return isCode(hash) ? .invite(hash) : .rejected
        case let .folder(_, slug): return isCode(slug) ? .folder(slug) : .rejected
        case let .joinCall(_, slug): return isCode(slug) ? .call(slug) : .rejected
        case let .socks(_, server): return (1 ... 65535).contains(server.port) && isHost(server.host) ? .proxy(server) : .rejected
        case .nothing, .unsupportedScheme(_, ""): return .rejected
        case .external: return web.map(ClientRoute.web) ?? .rejected
        default: return web.map(ClientRoute.web) ?? .unsupported
        }
    }

    private static func place(_ name: String, _ message: Int32?, _ action: Action? = nil) -> ClientRoute {
        let message = message.flatMap { $0 > 0 ? $0 : nil }
        if name.hasPrefix(privateTelegramPeerPrefix) {
            guard let id = Int64(name.dropFirst(privateTelegramPeerPrefix.count)), id > 0, id < 1 << 52 else { return .rejected }
            return .chat(.peer(PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id))), message: message, action: action)
        }
        if name.hasPrefix("@id") {
            guard let id = Int64(name.dropFirst(3)), id > 0, id < 1 << 52 else { return .rejected }
            return .chat(.peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))), message: message, action: action)
        }
        let name = name.hasPrefix("+") ? String(name.dropFirst()) : name
        guard (3 ... 32).contains(name.count), name.allSatisfy(isPlain), !commands.contains(name.lowercased()) else { return .rejected }
        return .chat(name.allSatisfy(\.isNumber) ? .phone(name) : .name(name), message: message, action: action)
    }

    private static func draft(_ text: String) -> String? {
        let shown = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 == "\n" || $0.properties.generalCategory != .control })).trimmingCharacters(in: .whitespacesAndNewlines)
        return shown.isEmpty ? nil : shown.hasPrefix("@") ? " " + shown : shown
    }

    private static func isPlain(_ character: Character) -> Bool { character.isASCII && (character.isLetter || character.isNumber || character == "_") }

    private static func isCode(_ text: String) -> Bool { !text.isEmpty && text.allSatisfy { isPlain($0) || $0 == "-" } }

    private static func isHost(_ host: String) -> Bool { !host.isEmpty && !host.contains { $0.isWhitespace || "/@?#\\".contains($0) } }
}
