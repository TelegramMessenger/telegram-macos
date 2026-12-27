import ContentDigest
import Foundation
import TelegramRust

struct LoomUpdateError: Error, CustomStringConvertible, Equatable {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

public enum LoomUpdateFormat {
    public static let maxArchive = 16 << 20
    public static let maxIndex = 1 << 20
    public static let maxManifest = 1 << 20
    public static let maxFiles = 1024
    public static let maxFile = 2 << 20
    public static let maxUnpacked = 32 << 20
    public static let maxSourceFiles = 4096
    public static let maxSourcePath = 240
    public static let indexSearchLimit = 20
    public static let recentDocumentsLimit = 100
    public static let maxSkin = 2 << 20
    public static let maxStringValue = 8192
    public static let protectedPrefixes = ["auth.", "passcode.", "proxy.", "recovery."]
    public static let protectedIds: Set<String> = ["settings.appupdate"]

    public static func isValidScreenId(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= 96 else { return false }
        var allowsDot = false
        for byte in id.utf8 {
            if byte == UInt8(ascii: ".") {
                guard allowsDot else { return false }
                allowsDot = false
            } else {
                guard isNameByte(byte) else { return false }
                allowsDot = true
            }
        }
        return id != "components" && !id.hasSuffix(".default")
    }

    public static func isSafeSourcePath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= maxSourcePath else { return false }
        var atStart = true
        for byte in path.utf8 {
            if byte == UInt8(ascii: "/") {
                guard !atStart else { return false }
                atStart = true
            } else {
                guard isNameByte(byte) || byte == UInt8(ascii: "+") || (!atStart && byte == UInt8(ascii: ".")) else { return false }
                atStart = false
            }
        }
        return !atStart
    }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "-"):
            return true
        default:
            return false
        }
    }

    public static func indexName(flavour: String) -> String {
        "loom-index-\(flavour).json"
    }

    public static func indexTag(flavour: String) -> String {
        "#loomindex_\(flavour)"
    }

    public static func isProtected(_ id: String) -> Bool {
        protectedIds.contains(id) || protectedPrefixes.contains { id.hasPrefix($0) }
    }

    public static func sha256(_ data: Data) -> String {
        SHA256Digest.hexadecimal(SHA256Digest.hash(data))
    }

    static func object(_ data: Data, limit: Int) throws -> [String: Any] {
        guard data.count <= limit, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LoomUpdateError("not a JSON object of at most \(limit) bytes")
        }
        return object
    }

    static func readDownload(_ url: URL, size expected: Int, limit: Int, what: String) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attributes[.size] as? NSNumber)?.intValue, size == expected, size <= limit else {
            throw LoomUpdateError("the downloaded \(what) is not \(expected) bytes")
        }
        return try Data(contentsOf: url)
    }

    static func writeJSON(_ object: Any, to url: URL, options: JSONSerialization.WritingOptions = [.sortedKeys], atomic: Bool = true, createDirectory: Bool = false) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: options)
        if createDirectory { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        try data.write(to: url, options: atomic ? .atomic : [])
    }

    static func integer(_ object: [String: Any], _ key: String) throws -> Int64 {
        guard let raw = object[key], type(of: raw) != Bool.self, let number = raw as? NSNumber,
              let code = Optional(String(cString: number.objCType)), code != "c", code != "B",
              let value = Int64(exactly: number.doubleValue), value >= 0 else {
            throw LoomUpdateError("\(key) is not a whole number")
        }
        return value
    }
}

struct LoomUpdateAnswer {
    private let bytes: [UInt8]
    private var place = 1

    init(_ answer: TelegramRustAnswer) throws {
        guard let bytes = answer.bytes, let state = bytes.first else { throw LoomUpdateError("the update can't be read") }
        guard state == 0 else { throw LoomUpdateError(String(decoding: bytes.dropFirst(), as: UTF8.self)) }
        self.bytes = bytes
    }

    mutating func bytes(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= bytes.count - place else { throw LoomUpdateError("the update can't be read") }
        defer { place += count }
        return bytes[place ..< place + count]
    }

    mutating func number() throws -> Int64 {
        try bytes(8).reversed().reduce(0) { $0 << 8 | Int64($1) }
    }

    mutating func flag() throws -> Bool {
        try bytes(1).first == 1
    }

    mutating func text() throws -> String {
        String(decoding: try bytes(Int(try number())), as: UTF8.self)
    }

    mutating func optional<Value>(_ read: (inout Self) throws -> Value) throws -> Value? {
        try flag() ? try read(&self) : nil
    }

    mutating func list<Value>(_ read: (inout Self) throws -> Value) throws -> [Value] {
        try (0 ..< Int(try number())).map { _ in try read(&self) }
    }
}

public struct LoomUpdateIndex {
    public struct Sources: Equatable {
        public let revision: Int64
        public let message: Int32
        public let size: Int
        public let sha256: String
        public let signature: Data

        static func read(_ answer: inout LoomUpdateAnswer) throws -> Sources {
            let file = try Baseline.read(&answer)
            return Sources(revision: try answer.number(), message: file.message, size: file.size, sha256: file.sha256, signature: file.signature)
        }
    }

    public struct Update: Equatable {
        public let revision: Int64
        public let message: Int32
        public let size: Int
        public let sha256: String
        public let signature: Data
        public let revert: Bool
        public var sources: Sources? = nil

        static func read(_ answer: inout LoomUpdateAnswer) throws -> Update {
            let file = try Baseline.read(&answer)
            return Update(revision: try answer.number(), message: file.message, size: file.size, sha256: file.sha256, signature: file.signature,
                          revert: try answer.flag(), sources: try answer.optional(Sources.read))
        }
    }

    public struct Baseline: Equatable {
        public let message: Int32
        public let size: Int
        public let sha256: String
        public let signature: Data

        static func read(_ answer: inout LoomUpdateAnswer) throws -> Baseline {
            Baseline(message: Int32(try answer.number()), size: Int(try answer.number()), sha256: try answer.text(), signature: Data(try answer.bytes(64)))
        }
    }

    public struct Build {
        public let flavour: String
        public let appBuild: String
        public let abi: String
        public let update: Update?
        public var baseline: Baseline? = nil

        static func read(_ answer: inout LoomUpdateAnswer) throws -> Build {
            Build(flavour: try answer.text(), appBuild: try answer.text(), abi: try answer.text(),
                  update: try answer.optional(Update.read), baseline: try answer.optional(Baseline.read))
        }
    }

    public let sequence: Int64
    public let builds: [Build]

    public static func parse(_ document: Data, publicKey: Data, verify: LoomUpdateStore.Verify, flavour expected: String? = nil) throws -> LoomUpdateIndex {
        var input = [UInt8](document)
        var signed = try LoomUpdateAnswer(telegram_screen_updates_signed(0, input, input.count))
        let content = Data(input.prefix(Int(try signed.number())))
        guard verify(content, Data(try signed.bytes(64)), publicKey) else { throw LoomUpdateError("the index signature does not verify") }
        if let expected { input += [0] + Array(expected.utf8) }
        var answer = try LoomUpdateAnswer(telegram_screen_updates_index(UInt64(document.count), input, input.count))
        return LoomUpdateIndex(sequence: try answer.number(), builds: try answer.list(Build.read))
    }

    public func build(flavour: String, appBuild: String) -> Build? {
        builds.first { $0.flavour == flavour && $0.appBuild == appBuild }
    }

    func matchingBuild(for configuration: LoomUpdateStore.Configuration) -> Build? {
        guard let build = build(flavour: configuration.flavour, appBuild: configuration.appBuild), build.abi == configuration.abi else {
            return nil
        }
        return build
    }
}

public struct LoomUpdateManifest {
    public struct File: Equatable {
        public let id: String
        public let sha256: String
        public let size: Int
        public var added = false

        static func read(_ answer: inout LoomUpdateAnswer) throws -> File {
            File(id: try answer.text(), sha256: try answer.text(), size: Int(try answer.number()), added: try answer.flag())
        }
    }

    public let flavour: String
    public let appBuild: String
    public let abi: String
    public let revision: Int64
    public let files: [File]
    public var strings: [String: String] = [:]
    public var skins: [File] = []

    public static func parse(_ data: Data) throws -> LoomUpdateManifest {
        let input = [UInt8](data)
        var answer = try LoomUpdateAnswer(telegram_screen_updates_manifest(0, input, input.count))
        return LoomUpdateManifest(flavour: try answer.text(), appBuild: try answer.text(), abi: try answer.text(), revision: try answer.number(),
                                  files: try answer.list(File.read),
                                  strings: Dictionary(try answer.list { (try $0.text(), try $0.text()) }, uniquingKeysWith: { first, _ in first }),
                                  skins: try answer.list(File.read))
    }
}

public struct LoomSourcesManifest {
    public enum Kind: String {
        case baseline
        case revision
    }

    public let kind: Kind
    public let flavour: String
    public let appBuild: String
    public let abi: String
    public let revision: Int64
    public let commit: String
    public let files: [LoomUpdateManifest.File]

    public static func parse(_ data: Data) throws -> LoomSourcesManifest {
        let input = [UInt8](data)
        var answer = try LoomUpdateAnswer(telegram_screen_updates_sources(0, input, input.count))
        return LoomSourcesManifest(kind: try answer.flag() ? .revision : .baseline, flavour: try answer.text(), appBuild: try answer.text(),
                                   abi: try answer.text(), revision: try answer.number(), commit: try answer.text(), files: try answer.list(LoomUpdateManifest.File.read))
    }
}
