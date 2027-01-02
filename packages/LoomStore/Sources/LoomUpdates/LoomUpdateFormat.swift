import ContentDigest
import Foundation
import TelegramRust

struct LoomUpdateError: Error, CustomStringConvertible, Equatable {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

let invalidUpdateReply = LoomUpdateError("unexpected update bridge failure")

extension TelegramRustReader {
    init(update raw: [UInt8]?) throws {
        guard let raw, let status = raw.first else { throw invalidUpdateReply }
        if status != 0 { throw LoomUpdateError(String(decoding: raw.dropFirst(), as: UTF8.self)) }
        self.init(raw)
        offset = 1
    }

    fileprivate mutating func files() throws -> [LoomUpdateManifest.File] {
        guard let count = items(of: 17) else { throw invalidUpdateReply }
        return try (0 ..< count).map { _ in
            guard let id = string(), let sha256 = string(), let size = u64(), let added = u8() else { throw invalidUpdateReply }
            return LoomUpdateManifest.File(id: id, sha256: sha256, size: Int(size), added: added != 0)
        }
    }

    fileprivate mutating func signedFile() throws -> (Int32, Int, String, Data) {
        guard let message = word(Int32.self), let size = u64(), let hash = string(), bytes.count - offset >= 64 else { throw invalidUpdateReply }
        defer { offset += 64 }
        return (message, Int(size), hash, Data(bytes[offset ..< offset + 64]))
    }
}

public enum LoomUpdateFormat {
    public static let maxArchive = 16 << 20
    public static let maxIndex = 1 << 20
    public static let maxManifest = 1 << 20
    public static let maxFile = 2 << 20
    public static let indexSearchLimit = 20
    public static let recentDocumentsLimit = 100
    public static let maxSkin = 2 << 20
    public static let maxStringValue = 8192

    static func checkName(_ kind: UInt64, _ text: String) -> Bool {
        let input = Array(text.utf8)
        var empty: UInt8 = 0
        return telegram_screen_updates_check_name(kind, input, input.count, &empty, 0) == TELEGRAM_RUST_DONE
    }

    public static func isValidScreenId(_ id: String) -> Bool { checkName(0, id) }
    public static func isProtected(_ id: String) -> Bool { checkName(2, id) }
    public static func indexName(flavour: String) -> String { "loom-index-\(flavour).json" }
    public static func indexTag(flavour: String) -> String { "#loomindex_\(flavour)" }
    public static func sha256(_ data: Data) -> String { SHA256Digest.hexadecimal(SHA256Digest.hash(data)) }

    public static func signedContent(_ data: Data) throws -> (content: Data, signature: Data) {
        let input = Array(data)
        var reader = try TelegramRustReader(update: telegram_screen_updates_signed_content(0, input, input.count).bytes)
        guard let length = reader.u64(), length <= data.count, reader.bytes.count - reader.offset == 64 else { throw invalidUpdateReply }
        return (data.subdata(in: data.startIndex ..< data.startIndex + Int(length)), Data(reader.bytes.suffix(64)))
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

public struct LoomUpdateIndex {
    public struct Sources: Equatable {
        public let revision: Int64
        public let message: Int32
        public let size: Int
        public let sha256: String
        public let signature: Data
    }

    public struct Update: Equatable {
        public let revision: Int64
        public let message: Int32
        public let size: Int
        public let sha256: String
        public let signature: Data
        public let revert: Bool
        public var sources: Sources? = nil
    }

    public struct Baseline: Equatable {
        public let message: Int32
        public let size: Int
        public let sha256: String
        public let signature: Data
    }

    public struct Build {
        public let flavour: String
        public let appBuild: String
        public let abi: String
        public let update: Update?
        public var baseline: Baseline? = nil
    }

    public let sequence: Int64
    public let builds: [Build]

    public static func parse(_ document: Data, publicKey: Data, verify: LoomUpdateStore.Verify, flavour expected: String? = nil) throws -> LoomUpdateIndex {
        let (content, signature) = try LoomUpdateFormat.signedContent(document)
        guard verify(content, signature, publicKey) else { throw LoomUpdateError("the index signature does not verify") }
        let expectedBytes = (expected ?? "").utf8
        var input = [UInt8]()
        input.reserveCapacity(5 + expectedBytes.count + document.count)
        input.append(expected == nil ? 0 : 1)
        input.append(counted: expectedBytes)
        input.append(contentsOf: document)
        var reader = try TelegramRustReader(update: telegram_screen_updates_index_parse(0, input, input.count).bytes)
        guard let sequence = reader.word(Int64.self), let count = reader.items(of: 14) else { throw invalidUpdateReply }
        let builds: [Build] = try (0 ..< count).map { _ in
            guard let flavour = reader.string(), let appBuild = reader.string(), let abi = reader.string(),
                  let hasUpdate = reader.u8() else { throw invalidUpdateReply }
            var update: Update?
            if hasUpdate != 0 {
                guard let revision = reader.word(Int64.self) else { throw invalidUpdateReply }
                let (message, size, sha256, sig) = try reader.signedFile()
                guard let revert = reader.u8(), let hasSources = reader.u8() else { throw invalidUpdateReply }
                var sources: Sources?
                if hasSources != 0 {
                    guard let sRev = reader.word(Int64.self) else { throw invalidUpdateReply }
                    let (sMsg, sSize, sSha, sSig) = try reader.signedFile()
                    sources = Sources(revision: sRev, message: sMsg, size: sSize, sha256: sSha, signature: sSig)
                }
                update = Update(revision: revision, message: message, size: size, sha256: sha256, signature: sig, revert: revert != 0, sources: sources)
            }
            var baseline: Baseline?
            guard let hasBaseline = reader.u8() else { throw invalidUpdateReply }
            if hasBaseline != 0 {
                let (bMsg, bSize, bSha, bSig) = try reader.signedFile()
                baseline = Baseline(message: bMsg, size: bSize, sha256: bSha, signature: bSig)
            }
            return Build(flavour: flavour, appBuild: appBuild, abi: abi, update: update, baseline: baseline)
        }
        return LoomUpdateIndex(sequence: sequence, builds: builds)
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
    }

    public let flavour: String
    public let appBuild: String
    public let abi: String
    public let revision: Int64
    public let files: [File]
    public var strings: [String: String] = [:]
    public var skins: [File] = []

    public static func parse(_ data: Data) throws -> LoomUpdateManifest {
        let input = Array(data)
        var reader = try TelegramRustReader(update: telegram_screen_updates_manifest_parse(0, input, input.count).bytes)
        guard let flavour = reader.string(), let appBuild = reader.string(), let abi = reader.string(),
              let revision = reader.word(Int64.self) else { throw invalidUpdateReply }
        let files = try reader.files()
        guard let stringCount = reader.items(of: 8) else { throw invalidUpdateReply }
        var strings = [String: String](minimumCapacity: stringCount)
        for _ in 0 ..< stringCount {
            guard let key = reader.string(), let value = reader.string() else { throw invalidUpdateReply }
            strings[key] = value
        }
        return LoomUpdateManifest(flavour: flavour, appBuild: appBuild, abi: abi, revision: revision, files: files, strings: strings, skins: try reader.files())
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
        let input = Array(data)
        var reader = try TelegramRustReader(update: telegram_screen_updates_sources_manifest_parse(0, input, input.count).bytes)
        guard let kind = reader.u8(), let flavour = reader.string(), let appBuild = reader.string(), let abi = reader.string(),
              let revision = reader.word(Int64.self), let commit = reader.string() else { throw invalidUpdateReply }
        return LoomSourcesManifest(kind: kind == 0 ? .baseline : .revision, flavour: flavour, appBuild: appBuild, abi: abi,
                                   revision: revision, commit: commit, files: try reader.files())
    }
}
