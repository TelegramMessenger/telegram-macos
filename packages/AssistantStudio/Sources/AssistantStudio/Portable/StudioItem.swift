import Foundation

struct StudioItem: Codable, Equatable {
    public struct Version: Codable, Equatable {
        public let version: String
        let date: Date
        let summary: String
        let grants: [String]
        let digest: String?
    }

    public let id: String
    public var name: String
    var versions: [Version]
    var removed: Bool

    public var current: Version? { versions.last }

    var defaultRollbackVersion: String? {
        removed ? current?.version : versions.dropLast().last?.version
    }

    func version(named name: String) -> Version? {
        versions.first { $0.version == name }
    }

    mutating func recordInstall(_ version: Version, name: String) -> [String] {
        self.name = name
        removed = false
        versions.append(version)
        let expired = versions.dropLast(30).map(\.version)
        versions.removeFirst(expired.count)
        return expired
    }
}
