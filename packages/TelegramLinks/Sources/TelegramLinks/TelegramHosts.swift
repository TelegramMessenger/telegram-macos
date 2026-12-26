import Foundation

public let telegramWebHosts = ["telegram.me", "telegram.dog", "t.me"]

public func isTelegramWebHost(_ host: String?) -> Bool {
    guard let host else { return false }
    return telegramWebHosts.contains(host.lowercased())
}

public func telegramPeerIdLink(_ url: URL) -> Int64? {
    guard isTelegramWebHost(url.host), url.path.hasPrefix("/@id"), let id = Int64(url.path.dropFirst("/@id".count)), id > 0 else { return nil }
    return id
}
