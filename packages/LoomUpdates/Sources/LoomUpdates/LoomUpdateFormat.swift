import CommonCrypto
import Foundation

public struct LoomUpdateError: Error, CustomStringConvertible, Equatable {
    public let description: String

    public init(_ description: String) {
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
    public static let protectedPrefixes = ["auth.", "passcode.", "proxy.", "recovery."]
    public static let protectedIds: Set<String> = ["settings.appupdate"]

    static let signaturePrefix = Data("<!-- telegram-loom-signature:\n".utf8)

    public static func isValidScreenId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 96 && !id.contains("..") && !id.hasPrefix(".") && id != "components" && !id.hasSuffix(".default")
            && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
    }

    public static func isSafeSourcePath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= maxSourcePath else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && !part.hasPrefix(".") && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-" || $0 == "+") }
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
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { bytes in
            _ = CC_SHA256(bytes.baseAddress, CC_LONG(bytes.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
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

    public let flavour: String?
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
        return LoomUpdateIndex(flavour: flavour, sequence: sequence, builds: parsed)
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
    }

    public let flavour: String
    public let appBuild: String
    public let abi: String
    public let revision: Int64
    public let revert: Bool
    public let files: [File]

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
            return File(id: id, sha256: sha.lowercased(), size: Int(size))
        }
        guard Set(parsed.map(\.id)).count == parsed.count else { throw LoomUpdateError("the manifest lists a screen twice") }
        return LoomUpdateManifest(flavour: try LoomUpdateFormat.string(object, "flavour"), appBuild: try LoomUpdateFormat.string(object, "appBuild"),
                                  abi: try LoomUpdateFormat.string(object, "abi"), revision: try LoomUpdateFormat.integer(object, "revision"),
                                  revert: object["revert"] as? Bool ?? false, files: parsed)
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
