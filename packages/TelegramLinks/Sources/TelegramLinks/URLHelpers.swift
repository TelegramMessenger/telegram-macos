import SwiftSignalKit
import Foundation
import TelegramCore
import NetworkPrimitives
import Strings
import TelegramRust

public func escape(with link:String, addPercent: Bool = true) -> String {
    let escaped = addPercent ? link.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? link : link
    return escaped.removingPercentEncoding ?? escaped
}

public func urlVars(with url: String, formEncoded: Bool = false) -> ([String: String], Set<String>) {
    var fields = LinkFields(telegram_link_query(formEncoded ? 1 : 0, Array(url.utf8), url.utf8.count))
    var vars: [String: String] = [:], flags: Set<String> = []
    while let name = fields.maybeText() {
        if let value = fields.maybeText() { vars[name] = value } else { flags.insert(name) }
    }
    return (vars, flags)
}

public func normalizedTelegramLinkQuery(_ url: String) -> String {
    guard !url.contains("?"), let separator = url.range(of: "&") else {
        return url
    }
    let scheme = url.prefix(while: { $0 != ":" }).lowercased()
    guard scheme == "tg" || scheme == "telegram" else {
        return url
    }
    return url.replacingCharacters(in: separator, with: "?")
}

public func affiliateReferrer(in link: String, startPrefixes: [String]) -> String? {
    let vars = urlVars(with: String(link.prefix { $0 != "#" })).0
    if let referrer = vars["ref"], !referrer.isEmpty { return referrer }
    guard let start = vars["start"], let prefix = startPrefixes.first(where: { !$0.isEmpty && start.hasPrefix($0) }) else { return nil }
    let referrer = start.dropFirst(prefix.count)
    return referrer.isEmpty ? nil : String(referrer)
}

public func isAddressedTelegramLink(_ link: String) -> Bool {
    URLComponents(string: link)?.scheme != nil || link.hasPrefix("@") || telegram_me.contains { link.lowercased().hasPrefix($0) }
}

public func proxySettings(from url: String) -> (ProxyServerSettings?, Bool) {
    if let settings = parseWebProxySettingsLink(url) { return (settings, true) }
    guard URL(string: url) != nil else { return (nil, false) }
    let link = url.nsstring
    guard link.hasPrefix(telegram_scheme) else {
        guard case let .socks(_, settings) = parseInAppLink(link, options: InAppLinkParsingOptions(hasApplyProxy: true)) else { return (nil, false) }
        return (settings, true)
    }
    let action = link.substring(from: telegram_scheme.length), vars = urlVars(with: url).0
    if action.hasPrefix("socks") { return (parseProxySettings(vars, mtp: false), true) }
    guard action.hasPrefix("proxy"), let settings = parseProxySettings(vars, mtp: true) else { return (nil, false) }
    return (settings, true)
}

public struct ParsedWalletUrl {
    public let address: String
    public let amount: Int64?
    public let comment: String?

    public init(address: String, amount: Int64?, comment: String?) {
        self.address = address
        self.amount = amount
        self.comment = comment
    }
}

public func parseWalletUrl(_ url: URL) -> ParsedWalletUrl? {
    guard url.scheme == "ton" && url.host == "transfer" else {
        return nil
    }
    var address: String?
    let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    if !path.isEmpty, !path.contains(where: { $0.isWhitespace }) {
        address = path
    }
    var amount: Int64?
    var comment: String?
    if let query = url.query, let components = URLComponents(string: "/?" + query), let queryItems = components.queryItems {
        for queryItem in queryItems {
            if let value = queryItem.value {
                if queryItem.name == "amount", !value.isEmpty, let amountValue = Int64(value) {
                    amount = amountValue
                } else if queryItem.name == "text", !value.isEmpty {
                    comment = value
                }
            }
        }
    }
    return address.flatMap { ParsedWalletUrl(address: $0, amount: amount, comment: comment) }
}

public enum ParsedSendGramsRecipient: Equatable {
    case username(String)
    case address(String)
}

public enum ParsedSendGramsLink: Equatable {
    case wallet
    case staking
    case send(recipient: ParsedSendGramsRecipient, amount: Int64?)
    case invalid
}

public func explicitUrl(_ url: String) -> String {
    url.hasPrefix("http:") || url.hasPrefix("https:") || url.range(of: "://") != nil ? url : "https://\(url)"
}

public func urlWithoutScheme(from url: URL) -> (url: String, host: String)? {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = components.host else { return nil }
    var urlString = host + components.path
    if let query = components.query, !query.isEmpty {
        urlString += "?" + query
    }

    if let fragment = components.fragment, !fragment.isEmpty {
        urlString += "#" + fragment
    }

    if urlString.hasSuffix("/") {
        _ = urlString.removeLast()
    }

    return (url: urlString, host: host)
}

public func autologinLink(_ link: String, token: String, domains: [String], isTestServer: Bool) -> String? {
    guard var components = URLComponents(string: link), let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
          let host = components.host?.lowercased(), domains.contains(where: { $0.lowercased() == host }),
          components.user == nil, components.password == nil else { return nil }
    components.scheme = "https"
    components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "autologin_token", value: token)] + (isTestServer ? [URLQueryItem(name: "_test", value: "1")] : [])
    guard let result = components.url, result.scheme == "https" else { return nil }
    return result.absoluteString
}

public func instantViewPage(account: Account, url: String) -> Signal<TelegramMediaWebpage?, NoError> {
    webpagePreview(account: account, urls: [url]) |> mapToSignal { result in
        guard case let .result(result) = result else { return .complete() }
        guard let page = result?.webpage else { return .single(nil) }
        guard case let .Loaded(content) = page.content else { return .complete() }
        return .single(content.instantPage == nil ? nil : page)
    }
}
