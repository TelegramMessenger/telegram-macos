import Foundation

public struct LoomPluginUpdateSource: Codable, Equatable {
    public let repository: String
    public let path: String?

    static let repositoryPrefix = "https://github.com/"
    static let hosts: Set<String> = ["github.com", "raw.githubusercontent.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"]

    var owner: String? { parts?.owner }

    private var parts: (owner: String, name: String)? {
        guard repository.utf8.count <= 160, repository.hasPrefix(Self.repositoryPrefix) else { return nil }
        let names = repository.dropFirst(Self.repositoryPrefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard names.count == 2, Self.owner(names[0]), Self.repositoryName(names[1]) else { return nil }
        return (String(names[0]), String(names[1]))
    }

    public var isValid: Bool {
        guard parts != nil else { return false }
        return path.map(Self.folder) ?? true
    }

    public var displayName: String {
        guard let parts else { return "" }
        return "github.com/\(parts.owner)/\(parts.name)" + (path.map { "/" + $0 } ?? "")
    }

    package var feedURL: URL? {
        guard isValid, let parts else { return nil }
        let folder = path.map { $0 + "/" } ?? ""
        return URL(string: "https://raw.githubusercontent.com/\(parts.owner)/\(parts.name)/HEAD/\(folder)index.json")
    }

    package func releaseAsset(_ text: String) -> URL? {
        guard let parts else { return nil }
        return Self.releaseAsset(text, owner: parts.owner, name: parts.name)
    }

    package static func releaseAsset(_ text: String, owner: String?, name: String?) -> URL? {
        guard text.utf8.count <= 512, text.hasPrefix(repositoryPrefix) else { return nil }
        let items = text.dropFirst(repositoryPrefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard items.count == 6, Self.owner(items[0]), repositoryName(items[1]),
              owner.map({ $0.lowercased() == items[0].lowercased() }) ?? true,
              name.map({ $0.lowercased() == items[1].lowercased() }) ?? true,
              items[2] == "releases", items[3] == "download",
              segment(items[4], limit: 128), segment(items[5], limit: 128), items[5].hasSuffix(".loomplugin"),
              let url = URL(string: text), allowedHost(url) else { return nil }
        return url
    }

    package static func allowedHost(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == "https",
              let host = parts.host, hosts.contains(host), parts.percentEncodedHost == host,
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443, parts.fragment == nil else { return false }
        return true
    }

    private static func letterOrDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }

    private static func owner(_ value: Substring) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...39).contains(bytes.count), bytes.first != 45, bytes.last != 45 else { return false }
        return bytes.allSatisfy { letterOrDigit($0) || $0 == 45 }
    }

    private static func repositoryName(_ value: Substring) -> Bool {
        segment(value, limit: 100) && !value.lowercased().hasSuffix(".git")
    }

    private static func segment(_ value: Substring, limit: Int) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...limit).contains(bytes.count), value != ".", value != ".." else { return false }
        return bytes.allSatisfy { letterOrDigit($0) || $0 == 45 || $0 == 46 || $0 == 95 }
    }

    private static func folder(_ value: String) -> Bool {
        let names = value.split(separator: "/", omittingEmptySubsequences: false)
        return value.utf8.count <= 200 && (1...8).contains(names.count) && names.allSatisfy { segment($0, limit: 100) }
    }
}
