import ContentDigest
import Foundation
import TelegramRust

struct LoomUpdateError: Error, CustomStringConvertible, Equatable {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

struct UpdateReader {
    let bytes: [UInt8]
    var offset = 1

    init(_ raw: [UInt8]?) throws {
        guard let raw, let status = raw.first else { throw LoomUpdateError("unexpected update bridge failure") }
        if status != 0 { throw LoomUpdateError(String(decoding: raw.dropFirst(), as: UTF8.self)) }
        self.bytes = raw
    }

    static func appendU32(_ value: Int, to out: inout [UInt8]) {
        let word = UInt32(truncatingIfNeeded: value)
        out.append(contentsOf: [UInt8(truncatingIfNeeded: word), UInt8(truncatingIfNeeded: word >> 8), UInt8(truncatingIfNeeded: word >> 16), UInt8(truncatingIfNeeded: word >> 24)])
    }

    mutating func u8() -> UInt8 { defer { offset += 1 }; return bytes[offset] }

    mutating func u32() -> Int {
        let value = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8) | (Int(bytes[offset + 2]) << 16) | (Int(bytes[offset + 3]) << 24)
        offset += 4
        return value
    }

    mutating func i32() -> Int32 { Int32(bitPattern: UInt32(truncatingIfNeeded: u32())) }

    mutating func u64() -> UInt64 {
        var value: UInt64 = 0
        for shift in 0 ..< 8 { value |= UInt64(bytes[offset + shift]) << (shift * 8) }
        offset += 8
        return value
    }

    mutating func i64() -> Int64 { Int64(bitPattern: u64()) }

    mutating func slice(_ count: Int) -> Data {
        defer { offset += count }
        return Data(bytes[offset ..< offset + count])
    }

    mutating func string() -> String {
        let count = u32()
        defer { offset += count }
        return String(decoding: bytes[offset ..< offset + count], as: UTF8.self)
    }

    mutating func files() -> [LoomUpdateManifest.File] {
        (0 ..< u32()).map { _ in
            LoomUpdateManifest.File(id: string(), sha256: string(), size: Int(u64()), added: u8() != 0)
        }
    }

    mutating func signedFile() -> (Int32, Int, String, Data) {
        (i32(), Int(u64()), string(), slice(64))
    }
}

public enum LoomUpdateFormat {
    public static let index = "telegram-loom-index-v1"
    public static let update = "telegram-loom-update-v1"
    public static let sources = "telegram-loom-sources-v1"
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
    public static let maxSkins = 32
    public static let maxSkin = 2 << 20
    public static let maxStrings = 4096
    public static let maxStringKey = 256
    public static let maxStringValue = 8192
    public static let protectedPrefixes = ["auth.", "passcode.", "proxy.", "recovery."]
    public static let protectedIds: Set<String> = ["settings.appupdate"]

    static func checkName(_ kind: UInt64, _ text: String) -> Bool {
        let input = Array(text.utf8)
        var empty: UInt8 = 0
        return telegram_screen_updates_check_name(kind, input, input.count, &empty, 0) == TELEGRAM_RUST_DONE
    }

    public static func isValidScreenId(_ id: String) -> Bool { checkName(0, id) }
    public static func isSafeSourcePath(_ path: String) -> Bool { checkName(1, path) }
    public static func isProtected(_ id: String) -> Bool { checkName(2, id) }
    public static func indexName(flavour: String) -> String { "loom-index-\(flavour).json" }
    public static func indexTag(flavour: String) -> String { "#loomindex_\(flavour)" }
    public static func sha256(_ data: Data) -> String { SHA256Digest.hexadecimal(SHA256Digest.hash(data)) }

    public static func signedContent(_ data: Data) throws -> (content: Data, signature: Data) {
        let input = Array(data)
        var reader = try UpdateReader(telegram_screen_updates_signed_content(0, input, input.count).bytes)
        let length = Int(reader.u64())
        return (data.subdata(in: data.startIndex ..< data.startIndex + length), reader.slice(64))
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
        let expectedBytes = expected.map { Array($0.utf8) } ?? []
        var input = [UInt8]()
        input.reserveCapacity(5 + expectedBytes.count + document.count)
        input.append(expected == nil ? 0 : 1)
        UpdateReader.appendU32(expectedBytes.count, to: &input)
        input.append(contentsOf: expectedBytes)
        input.append(contentsOf: document)
        var reader = try UpdateReader(telegram_screen_updates_index_parse(0, input, input.count).bytes)
        let sequence = reader.i64()
        let builds: [Build] = (0 ..< reader.u32()).map { _ in
            let flavour = reader.string(), appBuild = reader.string(), abi = reader.string()
            var update: Update?
            if reader.u8() != 0 {
                let revision = reader.i64()
                let (message, size, sha256, sig) = reader.signedFile()
                let revert = reader.u8() != 0
                var sources: Sources?
                if reader.u8() != 0 {
                    let sRev = reader.i64()
                    let (sMsg, sSize, sSha, sSig) = reader.signedFile()
                    sources = Sources(revision: sRev, message: sMsg, size: sSize, sha256: sSha, signature: sSig)
                }
                update = Update(revision: revision, message: message, size: size, sha256: sha256, signature: sig, revert: revert, sources: sources)
            }
            var baseline: Baseline?
            if reader.u8() != 0 {
                let (bMsg, bSize, bSha, bSig) = reader.signedFile()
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

        static func parseList(_ entries: [[String: Any]], maxSize: Int, allowAdded: Bool = false, manifest: String = "the manifest", noun: String = "screen") throws -> [File] {
            let parsed = try entries.map { entry -> File in
                guard let id = entry["id"] as? String, !id.isEmpty, id.utf8.count <= 256,
                      let sha = entry["sha256"] as? String, !sha.isEmpty, sha.utf8.count <= 256 else {
                    throw LoomUpdateError("\(manifest) lists an invalid \(noun)")
                }
                let size = try LoomUpdateFormat.integer(entry, "size")
                guard LoomUpdateFormat.isValidScreenId(id), sha.count == 64, size > 0, size <= Int64(maxSize) else {
                    throw LoomUpdateError("\(manifest) lists an invalid \(noun)")
                }
                return File(id: id, sha256: sha.lowercased(), size: Int(size), added: allowAdded && (entry["added"] as? Bool ?? false))
            }
            guard Set(parsed.map(\.id)).count == parsed.count else { throw LoomUpdateError("\(manifest) lists a \(noun) twice") }
            return parsed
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
        let input = Array(data)
        var reader = try UpdateReader(telegram_screen_updates_manifest_parse(0, input, input.count).bytes)
        let flavour = reader.string(), appBuild = reader.string(), abi = reader.string()
        let revision = reader.i64()
        let files = reader.files()
        let stringCount = reader.u32()
        var strings = [String: String](minimumCapacity: stringCount)
        for _ in 0 ..< stringCount { strings[reader.string()] = reader.string() }
        return LoomUpdateManifest(flavour: flavour, appBuild: appBuild, abi: abi, revision: revision, files: files, strings: strings, skins: reader.files())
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
        var reader = try UpdateReader(telegram_screen_updates_sources_manifest_parse(0, input, input.count).bytes)
        let kind: Kind = reader.u8() == 0 ? .baseline : .revision
        return LoomSourcesManifest(kind: kind, flavour: reader.string(), appBuild: reader.string(), abi: reader.string(),
                                   revision: reader.i64(), commit: reader.string(), files: reader.files())
    }
}
