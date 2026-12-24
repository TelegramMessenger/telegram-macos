import Foundation

public struct RemoteAnimationManifest: Codable, Equatable {
    public struct Entry: Codable, Equatable {
        public var name: String
        public var ext: String
        public var sha256: String
        public var size: Int64
        public var remote: Bool
        public var messageId: Int32

        private enum CodingKeys: String, CodingKey {
            case name, ext, sha256, size, remote, messageId
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.name = try container.decode(String.self, forKey: .name)
            self.ext = try container.decodeIfPresent(String.self, forKey: .ext) ?? "tgs"
            self.sha256 = try container.decode(String.self, forKey: .sha256)
            self.size = try container.decode(Int64.self, forKey: .size)
            self.remote = try container.decode(Bool.self, forKey: .remote)
            self.messageId = try container.decode(Int32.self, forKey: .messageId)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(self.name, forKey: .name)
            if self.ext != "tgs" {
                try container.encode(self.ext, forKey: .ext)
            }
            try container.encode(self.sha256, forKey: .sha256)
            try container.encode(self.size, forKey: .size)
            try container.encode(self.remote, forKey: .remote)
            try container.encode(self.messageId, forKey: .messageId)
        }

        public var fileName: String {
            return remoteResourceKey(name: self.name, ext: self.ext)
        }
    }

    public var version: Int
    public var channelId: Int64
    public var username: String
    public var entries: [Entry]

    public init(version: Int, channelId: Int64, username: String, entries: [Entry]) {
        self.version = version
        self.channelId = channelId
        self.username = username
        self.entries = entries
    }

    public var formatted: Data {
        func quote(_ value: String) -> String {
            var result = "\""
            for scalar in value.unicodeScalars {
                switch scalar {
                case "\"":
                    result += "\\\""
                case "\\":
                    result += "\\\\"
                default:
                    if scalar.value < 0x20 || scalar.value > 0x7e {
                        result += String(format: "\\u%04x", scalar.value)
                    } else {
                        result.unicodeScalars.append(scalar)
                    }
                }
            }
            return result + "\""
        }
        var lines: [String] = ["{", " \"channelId\": \(self.channelId),"]
        if self.entries.isEmpty {
            lines.append(" \"entries\": [],")
        } else {
            lines.append(" \"entries\": [")
            for (index, entry) in self.entries.enumerated() {
                var fields: [(String, String)] = []
                if entry.ext != "tgs" {
                    fields.append(("ext", quote(entry.ext)))
                }
                fields.append(("messageId", "\(entry.messageId)"))
                fields.append(("name", quote(entry.name)))
                fields.append(("remote", entry.remote ? "true" : "false"))
                fields.append(("sha256", quote(entry.sha256)))
                fields.append(("size", "\(entry.size)"))
                lines.append("  {")
                for (fieldIndex, field) in fields.enumerated() {
                    lines.append("   \"\(field.0)\": \(field.1)" + (fieldIndex == fields.count - 1 ? "" : ","))
                }
                lines.append(index == self.entries.count - 1 ? "  }" : "  },")
            }
            lines.append(" ],")
        }
        lines.append(" \"username\": \(quote(self.username)),")
        lines.append(" \"version\": \(self.version)")
        lines.append("}")
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    public static let maximumSize: Int64 = 2 * 1024 * 1024

    public var hasChannel: Bool {
        return self.channelId != 0 && !self.username.isEmpty
    }

    public var downloads: [String: Entry] {
        guard self.hasChannel else { return [:] }
        var result: [String: Entry] = [:]
        for entry in self.entries {
            guard entry.remote, entry.messageId > 0, entry.size > 0, entry.size <= Self.maximumSize,
                  entry.sha256.count == 64, entry.sha256.allSatisfy({ "0123456789abcdef".contains($0) }),
                  !entry.ext.isEmpty, entry.ext.count <= 8, entry.ext.allSatisfy({ "abcdefghijklmnopqrstuvwxyz0123456789".contains($0) }) else {
                continue
            }
            result[entry.fileName] = entry
        }
        return result
    }
}
