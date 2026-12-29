import Foundation

public struct RemoteAnimationManifest: Codable, Equatable {
    public struct Entry: Codable, Equatable {
        public var name: String
        public var ext: String
        public var sha256: String
        public var size: Int64
        public var remote: Bool
        public var messageId: Int32

        private enum CodingKeys: String, CodingKey { case name, ext, sha256, size, remote, messageId }

        public init(name: String, ext: String, sha256: String, size: Int64, remote: Bool, messageId: Int32) {
            (self.name, self.ext, self.sha256, self.size, self.remote, self.messageId) = (name, ext, sha256, size, remote, messageId)
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            ext = try c.decodeIfPresent(String.self, forKey: .ext) ?? "tgs"
            sha256 = try c.decode(String.self, forKey: .sha256)
            size = try c.decode(Int64.self, forKey: .size)
            remote = try c.decode(Bool.self, forKey: .remote)
            messageId = try c.decode(Int32.self, forKey: .messageId)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(name, forKey: .name)
            if ext != "tgs" { try c.encode(ext, forKey: .ext) }
            try c.encode(sha256, forKey: .sha256)
            try c.encode(size, forKey: .size)
            try c.encode(remote, forKey: .remote)
            try c.encode(messageId, forKey: .messageId)
        }

        public var fileName: String { remoteResourceKey(name: name, ext: ext) }
    }

    public var version: Int
    public var channelId: Int64
    public var username: String
    public var entries: [Entry]

    public init(version: Int, channelId: Int64, username: String, entries: [Entry]) {
        (self.version, self.channelId, self.username, self.entries) = (version, channelId, username, entries)
    }

    public var formatted: Data {
        func quote(_ value: String) -> String {
            var result = "\""
            for scalar in value.unicodeScalars {
                if scalar == "\"" { result += "\\\"" }
                else if scalar == "\\" { result += "\\\\" }
                else if scalar.value < 0x20 || scalar.value > 0x7e { result += scalar.utf16.map { String(format: "\\u%04x", $0) }.joined() }
                else { result.unicodeScalars.append(scalar) }
            }
            return result + "\""
        }
        var lines = ["{", " \"channelId\": \(channelId),"]
        if entries.isEmpty {
            lines.append(" \"entries\": [],")
        } else {
            lines.append(" \"entries\": [")
            for (index, entry) in entries.enumerated() {
                var fields: [(String, String)] = entry.ext != "tgs" ? [("ext", quote(entry.ext))] : []
                fields += [("messageId", "\(entry.messageId)"), ("name", quote(entry.name)), ("remote", entry.remote ? "true" : "false"), ("sha256", quote(entry.sha256)), ("size", "\(entry.size)")]
                lines.append("  {")
                for (i, field) in fields.enumerated() { lines.append("   \"\(field.0)\": \(field.1)" + (i == fields.count - 1 ? "" : ",")) }
                lines.append(index == entries.count - 1 ? "  }" : "  },")
            }
            lines.append(" ],")
        }
        lines += [" \"username\": \(quote(username)),", " \"version\": \(version)", "}"]
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    public static let maximumSize: Int64 = 2 * 1024 * 1024
    public var hasChannel: Bool { channelId != 0 && !username.isEmpty }

    public var downloads: [String: Entry] {
        guard hasChannel else { return [:] }
        var result: [String: Entry] = [:]
        for entry in entries where entry.remote && entry.messageId > 0 && entry.size > 0 && entry.size <= Self.maximumSize
            && entry.sha256.count == 64 && entry.sha256.allSatisfy({ "0123456789abcdef".contains($0) })
            && !entry.ext.isEmpty && entry.ext.count <= 8 && entry.ext.allSatisfy({ "abcdefghijklmnopqrstuvwxyz0123456789".contains($0) }) {
            result[entry.fileName] = entry
        }
        return result
    }
}
