import Foundation
import TelegramRust

public struct LoomPluginUpdateSource: Codable, Equatable {
    public let repository: String
    public let path: String?

    static let hosts: Set<String> = ["github.com", "raw.githubusercontent.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"]

    private var repositoryName: Substring { repository.dropFirst("https://github.com/".count) }

    var owner: String? {
        guard validRepository(path: nil) else { return nil }
        return repositoryName.split(separator: "/").first.map(String.init)
    }

    private func validRepository(path: String?) -> Bool {
        guard !repository.isEmpty, repository.utf8.count <= 160, (path?.utf8.count ?? 0) <= 200 else { return false }
        var input = Array(repository.utf8)
        if let path { input.append(contentsOf: path.utf8) }
        var empty: UInt8 = 0
        return telegram_plugin_update_source(path == nil ? 0 : UInt64(repository.utf8.count), input, input.count, &empty, 0) == TELEGRAM_RUST_DONE
    }

    public var isValid: Bool { validRepository(path: path) }

    public var displayName: String {
        guard validRepository(path: nil) else { return "" }
        return "github.com/\(repositoryName)" + (path.map { "/" + $0 } ?? "")
    }

    package var feedURL: URL? {
        guard isValid else { return nil }
        let folder = path.map { $0 + "/" } ?? ""
        return URL(string: "https://raw.githubusercontent.com/\(repositoryName)/HEAD/\(folder)index.json")
    }

    package func releaseAsset(_ text: String) -> URL? {
        Self.releaseAsset(text, repository: repository)
    }

    package static func releaseAsset(_ text: String, repository: String?) -> URL? {
        guard repository != "", (repository?.utf8.count ?? 0) <= 160, text.utf8.count <= 512 else { return nil }
        var input = Array((repository ?? "").utf8)
        let length = input.count
        input.append(contentsOf: text.utf8)
        var empty: UInt8 = 0
        guard telegram_plugin_release_asset(UInt64(length), input, input.count, &empty, 0) == TELEGRAM_RUST_DONE,
              let url = URL(string: text), allowedHost(url) else { return nil }
        return url
    }

    package static func allowedHost(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == "https",
              let host = parts.host, hosts.contains(host), parts.percentEncodedHost == host,
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443, parts.fragment == nil else { return false }
        return true
    }
}
