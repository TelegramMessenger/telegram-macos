import CommonCrypto
import Foundation

struct LoomUpdateError: Error, CustomStringConvertible, Equatable {
    let description: String

    init(_ description: String) {
        self.description = description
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

    static let signaturePrefix = Data("<!-- telegram-loom-signature:\n".utf8)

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
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        var chunk = [UInt8](repeating: 0, count: min(data.count, 1 << 16))
        var offset = 0
        while offset < data.count {
            let length = min(chunk.count, data.count - offset)
            data.copyBytes(to: &chunk, from: data.startIndex + offset ..< data.startIndex + offset + length)
            CC_SHA256_Update(&context, chunk, CC_LONG(length))
            offset += length
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        let digits = Array("0123456789abcdef".utf8)
        var hex = [UInt8]()
        hex.reserveCapacity(digest.count * 2)
        for byte in digest {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 15)])
        }
        return String(decoding: hex, as: UTF8.self)
    }

    public static func signedContent(_ data: Data) throws -> (content: Data, signature: Data) {
        guard data.count <= maxIndex else { throw LoomUpdateError("the index is over \(maxIndex) bytes") }
        guard let marker = data.range(of: signaturePrefix, options: .backwards),
              let trailer = String(data: data[marker.upperBound...], encoding: .utf8) else {
            throw LoomUpdateError("the index is not signed")
        }
        let lines = trailer.components(separatedBy: "\n")
        let offset = marker.lowerBound - data.startIndex
        guard lines.count == 4, lines[0].hasPrefix("edSignature: "), lines[1].hasPrefix("length: "), lines[2] == "-->", lines[3].isEmpty,
              let signature = Data(base64Encoded: String(lines[0].dropFirst("edSignature: ".count))), signature.count == 64,
              let length = Int(lines[1].dropFirst("length: ".count)), length == offset else {
            throw LoomUpdateError("the index signature is malformed")
        }
        return (data.subdata(in: data.startIndex ..< marker.lowerBound), signature)
    }

    static func object(_ data: Data, limit: Int) throws -> [String: Any] {
        guard data.count <= limit, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LoomUpdateError("not a JSON object of at most \(limit) bytes")
        }
        return object
    }

    static func string(_ object: [String: Any], _ key: String) throws -> String {
        guard let value = object[key] as? String, !value.isEmpty, value.utf8.count <= 256 else {
            throw LoomUpdateError("\(key) is missing")
        }
        return value
    }

    static func integer(_ object: [String: Any], _ key: String) throws -> Int64 {
        guard let number = object[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let value = Int64(exactly: number.doubleValue), value >= 0 else {
            throw LoomUpdateError("\(key) is not a whole number")
        }
        return value
    }
}

public struct LoomUpdateIndex {
    struct SignedFile {
        let message: Int32
        let size: Int
        let sha256: String
        let signature: Data

        static func parse(_ entry: [String: Any], what: String) throws -> SignedFile {
            let message = try LoomUpdateFormat.integer(entry, "message")
            let size = try LoomUpdateFormat.integer(entry, "size")
            let sha = try LoomUpdateFormat.string(entry, "sha256")
            let encoded = try LoomUpdateFormat.string(entry, "signature")
            guard message > 0, message <= Int64(Int32.max), size > 0, size <= Int64(LoomUpdateFormat.maxArchive), sha.count == 64,
                  let signature = Data(base64Encoded: encoded), signature.count == 64 else {
                throw LoomUpdateError("\(what) entry is malformed")
            }
            return SignedFile(message: Int32(message), size: Int(size), sha256: sha.lowercased(), signature: signature)
        }
    }

    public struct Sources: Equatable {
        public let revision: Int64
        public let message: Int32
        public let size: Int
        public let sha256: String
        public let signature: Data

        static func parse(_ entry: [String: Any]) throws -> Sources {
            let file = try SignedFile.parse(entry, what: "a sources")
            let revision = try LoomUpdateFormat.integer(entry, "revision")
            return Sources(revision: revision, message: file.message, size: file.size, sha256: file.sha256, signature: file.signature)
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

        static func parse(_ entry: [String: Any]) throws -> Update {
            let file = try SignedFile.parse(entry, what: "an update")
            let revision = try LoomUpdateFormat.integer(entry, "revision")
            let revert = entry["revert"] as? Bool ?? false
            var sources: Sources?
            if !revert, let listed = entry["sources"] as? [String: Any], let parsed = try? Sources.parse(listed), parsed.revision == revision {
                sources = parsed
            }
            return Update(revision: revision, message: file.message, size: file.size, sha256: file.sha256, signature: file.signature, revert: revert, sources: sources)
        }
    }

    public struct Baseline: Equatable {
        public let message: Int32
        public let size: Int
        public let sha256: String
        public let signature: Data

        static func parse(_ entry: [String: Any]) throws -> Baseline {
            let file = try SignedFile.parse(entry, what: "a baseline")
            return Baseline(message: file.message, size: file.size, sha256: file.sha256, signature: file.signature)
        }
    }

    public struct Build {
        public let flavour: String
        public let appBuild: String
        public let abi: String
        public let update: Update?
        public var baseline: Baseline? = nil

        static func parse(_ build: [String: Any]) throws -> Build {
            let update = try (build["update"] as? [String: Any]).map(Update.parse)
            let baseline = (build["baseline"] as? [String: Any]).flatMap { try? Baseline.parse($0) }
            let flavour = try LoomUpdateFormat.string(build, "flavour")
            let appBuild = try LoomUpdateFormat.string(build, "appBuild")
            let abi = try LoomUpdateFormat.string(build, "abi")
            return Build(flavour: flavour, appBuild: appBuild, abi: abi, update: update, baseline: baseline)
        }
    }

    public let sequence: Int64
    public let builds: [Build]

    public static func parse(_ document: Data, publicKey: Data, verify: LoomUpdateStore.Verify, flavour expected: String? = nil) throws -> LoomUpdateIndex {
        let (content, signature) = try LoomUpdateFormat.signedContent(document)
        guard verify(content, signature, publicKey) else { throw LoomUpdateError("the index signature does not verify") }
        let object = try LoomUpdateFormat.object(content, limit: LoomUpdateFormat.maxIndex)
        guard object["format"] as? String == LoomUpdateFormat.index, let builds = object["builds"] as? [[String: Any]], builds.count <= 256 else {
            throw LoomUpdateError("not a Loom update index")
        }
        let flavour = object["flavour"] as? String
        let sequence = object["sequence"] == nil ? 0 : try LoomUpdateFormat.integer(object, "sequence")
        let parsed = try builds.map(Build.parse)
        if let expected {
            guard let flavour else { throw LoomUpdateError("the index names no flavour, so it is not \(expected)'s") }
            guard flavour == expected else { throw LoomUpdateError("the index is \(flavour)'s, not \(expected)'s") }
            guard object["sequence"] != nil else { throw LoomUpdateError("the \(expected) index has no sequence") }
            if let stray = parsed.first(where: { $0.flavour != expected }) {
                throw LoomUpdateError("the \(expected) index lists a \(stray.flavour) build")
            }
        }
        return LoomUpdateIndex(sequence: sequence, builds: parsed)
    }

    public func build(flavour: String, appBuild: String) -> Build? {
        builds.first { $0.flavour == flavour && $0.appBuild == appBuild }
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
        let object = try LoomUpdateFormat.object(data, limit: LoomUpdateFormat.maxManifest)
        guard object["format"] as? String == LoomUpdateFormat.update, let files = object["files"] as? [[String: Any]], files.count <= LoomUpdateFormat.maxFiles else {
            throw LoomUpdateError("not a Loom update manifest")
        }
        let parsed = try files.map { file -> File in
            let id = try LoomUpdateFormat.string(file, "id")
            let sha = try LoomUpdateFormat.string(file, "sha256")
            let size = try LoomUpdateFormat.integer(file, "size")
            guard LoomUpdateFormat.isValidScreenId(id), sha.count == 64, size > 0, size <= Int64(LoomUpdateFormat.maxFile) else {
                throw LoomUpdateError("the manifest lists an invalid screen")
            }
            return File(id: id, sha256: sha.lowercased(), size: Int(size), added: file["added"] as? Bool ?? false)
        }
        guard Set(parsed.map(\.id)).count == parsed.count else { throw LoomUpdateError("the manifest lists a screen twice") }
        return LoomUpdateManifest(flavour: try LoomUpdateFormat.string(object, "flavour"), appBuild: try LoomUpdateFormat.string(object, "appBuild"),
                                  abi: try LoomUpdateFormat.string(object, "abi"), revision: try LoomUpdateFormat.integer(object, "revision"),
                                  files: parsed, strings: try strings(object["strings"]), skins: try skins(object["skins"]))
    }

    static func skins(_ value: Any?) throws -> [File] {
        guard let value else { return [] }
        guard let entries = value as? [[String: Any]], entries.count <= LoomUpdateFormat.maxSkins else {
            throw LoomUpdateError("the manifest's skins are not a list of at most \(LoomUpdateFormat.maxSkins)")
        }
        let parsed = try entries.map { entry -> File in
            let id = try LoomUpdateFormat.string(entry, "id")
            let sha = try LoomUpdateFormat.string(entry, "sha256")
            let size = try LoomUpdateFormat.integer(entry, "size")
            guard LoomUpdateFormat.isValidScreenId(id), sha.count == 64, size > 0, size <= Int64(LoomUpdateFormat.maxSkin) else {
                throw LoomUpdateError("the manifest lists an invalid skin")
            }
            return File(id: id, sha256: sha.lowercased(), size: Int(size))
        }
        guard Set(parsed.map(\.id)).count == parsed.count else { throw LoomUpdateError("the manifest lists a skin twice") }
        return parsed
    }

    static func strings(_ value: Any?) throws -> [String: String] {
        guard let value else { return [:] }
        guard let table = value as? [String: String], table.count <= LoomUpdateFormat.maxStrings else {
            throw LoomUpdateError("the manifest's strings are not a table of at most \(LoomUpdateFormat.maxStrings) texts")
        }
        for (key, text) in table {
            guard !key.isEmpty, key.utf8.count <= LoomUpdateFormat.maxStringKey, key.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value != 0x7f }),
                  text.utf8.count <= LoomUpdateFormat.maxStringValue else {
                throw LoomUpdateError("the manifest's strings hold an invalid entry")
            }
        }
        return table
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
        let object = try LoomUpdateFormat.object(data, limit: LoomUpdateFormat.maxManifest)
        guard object["format"] as? String == LoomUpdateFormat.sources, let kind = (object["kind"] as? String).flatMap(Kind.init(rawValue:)),
              let files = object["files"] as? [[String: Any]], files.count <= LoomUpdateFormat.maxSourceFiles else {
            throw LoomUpdateError("not a Loom sources manifest")
        }
        let parsed = try files.map { file -> LoomUpdateManifest.File in
            let id = try LoomUpdateFormat.string(file, "id")
            let sha = try LoomUpdateFormat.string(file, "sha256")
            let size = try LoomUpdateFormat.integer(file, "size")
            guard LoomUpdateFormat.isValidScreenId(id), sha.count == 64, size > 0, size <= Int64(LoomUpdateFormat.maxFile) else {
                throw LoomUpdateError("the sources manifest lists an invalid screen")
            }
            return LoomUpdateManifest.File(id: id, sha256: sha.lowercased(), size: Int(size))
        }
        guard Set(parsed.map(\.id)).count == parsed.count else { throw LoomUpdateError("the sources manifest lists a screen twice") }
        let revision = kind == .revision ? try LoomUpdateFormat.integer(object, "revision") : 0
        let commit = String(((object["commit"] as? String) ?? "").prefix(40))
        return LoomSourcesManifest(kind: kind, flavour: try LoomUpdateFormat.string(object, "flavour"), appBuild: try LoomUpdateFormat.string(object, "appBuild"),
                                   abi: try LoomUpdateFormat.string(object, "abi"), revision: revision, commit: commit, files: parsed)
    }
}
