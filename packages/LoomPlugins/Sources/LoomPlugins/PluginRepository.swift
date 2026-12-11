import CryptoKit
import Foundation

enum LoomPluginInstallFailure: Error {
    case repositoryUnavailable, repositoryLink, repositorySignature, repositoryPackage, localSignature
}

public struct LoomPluginInstallTrust {
    public static let publisherKeyID = "telegram-plugins-v1"
    static let developerKeyID = "app-developer-cms-v1"

    let official: LoomPluginPackage.VerifySignature?
    let developer: LoomPluginPackage.VerifySignature
    let publisherSigner: String?

    @available(macOS 10.15, *)
    public init(publisherKey: Data?) {
        let key = publisherKey.flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }
        official = key.map { LoomPluginPackage.ed25519(keys: [Self.publisherKeyID: $0]) }
        publisherSigner = key.map(LoomPluginPackage.signerID)
        developer = LoomPluginDeveloperVerifier.verify
    }

    init(official: LoomPluginPackage.VerifySignature?, publisherSigner: String? = nil, developer: @escaping LoomPluginPackage.VerifySignature) {
        self.official = official
        self.publisherSigner = publisherSigner
        self.developer = developer
    }

    public var verifier: LoomPluginPackage.VerifySignature {
        { signature, digest in
            if signature.keyID == Self.developerKeyID { return try developer(signature, digest) }
            guard let official else { throw LoomPluginInstallFailure.localSignature }
            return try official(signature, digest)
        }
    }

    func local(_ data: Data, compile: @escaping LoomPluginPackage.Compile,
               importModel: LoomPluginPackage.ImportModel? = nil) throws -> LoomPluginPackage {
        try local(files: LoomPluginArchive.files(data), compile: compile, importModel: importModel)
    }

    func local(files: [String: Data], compile: @escaping LoomPluginPackage.Compile,
               importModel: LoomPluginPackage.ImportModel? = nil) throws -> LoomPluginPackage {
        let signature = try? Self.signature(in: files)
        guard let signature,
              let digest = LoomPluginArchive.digestBytes(LoomPluginPackage.hash(files)),
              let signer = try? verifier(signature, digest) else { throw LoomPluginInstallFailure.localSignature }
        return try LoomPluginPackage(files: files, verifier: { _, _ in signer }, compile: compile, importModel: importModel)
    }

    package static func signature(in files: [String: Data]) throws -> LoomPluginSignature {
        guard let bytes = files["signature.json"], bytes.count <= LoomPluginPackage.maxSignature else {
            throw LoomPluginInstallFailure.localSignature
        }
        return try LoomPluginMetadata.decode(LoomPluginSignature.self, from: bytes)
    }


}

public struct LoomPluginRepository {
    public struct Entry: Codable, Equatable {
        public let id: String
        public let name: String
        public let author: String
        public let version: LoomPluginVersion
        public let digest: String

        package init(id: String, name: String, author: String, version: LoomPluginVersion, digest: String) {
            self.id = id
            self.name = name
            self.author = author
            self.version = version
            self.digest = digest
        }
    }

    struct Index: Codable {
        let format: Int
        let entries: [Entry]
    }

    struct Envelope: Codable {
        let payload: Data
        let signature: LoomPluginSignature
    }

    package typealias Fetch = (URL, Int, @escaping (Result<Data, Error>) -> Void) -> () -> Void
    static let indexLimit = 1024 * 1024
    private let base: URL
    private let verify: LoomPluginPackage.VerifySignature
    private let fetch: Fetch
    package let signer: String?
    private let metadataQueue = DispatchQueue(label: "LoomPlugins.repositoryMetadata", qos: .userInitiated)

    public init?(baseURL: URL, trust: LoomPluginInstallTrust) {
        guard let safe = LoomPluginNetwork.url(baseURL.absoluteString), let verify = trust.official else { return nil }
        self.init(base: safe, verify: verify, signer: trust.publisherSigner, fetch: LoomPluginNetwork.download)
        guard let parts = URLComponents(url: safe, resolvingAgainstBaseURL: false),
              parts.query == nil, !parts.percentEncodedPath.contains("%"),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
    }

    package init(base: URL, verify: @escaping LoomPluginPackage.VerifySignature, signer: String? = nil, fetch: @escaping Fetch) {
        self.base = base
        self.verify = verify
        self.signer = signer
        self.fetch = fetch
    }

    var displayName: String {
        let path = base.path.hasSuffix("/") ? String(base.path.dropLast()) : base.path
        return (base.host ?? "") + path
    }

    package func index(_ complete: @escaping (Result<[Entry], Error>) -> Void) -> () -> Void {
        fetch(base.appendingPathComponent("index.json"), Self.indexLimit) { result in
            if !LoomPluginMetadata.usesService {
                complete(result.flatMap { data in Result { try decodeIndex(data) } })
                return
            }
            metadataQueue.async {
                let decoded = result.flatMap { data in Result { try decodeIndex(data) } }
                DispatchQueue.main.async { complete(decoded) }
            }
        }
    }

    func query(_ query: String, in entries: [Entry]) throws -> [Entry] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 2048 else { throw LoomPluginInstallFailure.repositoryLink }
        guard !text.isEmpty else { return entries }
        if text.contains("://") {
            guard let url = URL(string: text), let id = url.pathComponents.last, Self.validID(id),
                  url.absoluteString == link(id).absoluteString,
                  let entry = entries.first(where: { $0.id == id }) else {
                throw LoomPluginInstallFailure.repositoryLink
            }
            return [entry]
        }
        return entries.filter {
            $0.name.localizedCaseInsensitiveContains(text) || $0.author.localizedCaseInsensitiveContains(text) ||
            $0.id.localizedCaseInsensitiveContains(text)
        }
    }

    func link(_ id: String) -> URL {
        base.appendingPathComponent("plugins").appendingPathComponent(id)
    }

    package func archive(_ entry: Entry, complete: @escaping (Result<Data, Error>) -> Void) -> () -> Void {
        guard Self.validID(entry.id) else {
            complete(.failure(LoomPluginInstallFailure.repositoryLink))
            return {}
        }
        let url = base.appendingPathComponent("packages").appendingPathComponent(entry.id)
            .appendingPathComponent(entry.version.description + ".loomplugin")
        return fetch(url, LoomPluginPackage.maxArchive, complete)
    }

    package func package(_ data: Data, entry: Entry, compile: @escaping LoomPluginPackage.Compile,
                         importModel: LoomPluginPackage.ImportModel? = nil,
                         decodeAudio: LoomPluginPackage.DecodeAudio? = nil) throws -> LoomPluginPackage {
        let files = try LoomPluginArchive.files(data)
        guard LoomPluginPackage.hash(files) == entry.digest,
              let digest = LoomPluginArchive.digestBytes(entry.digest),
              let signature = try? LoomPluginInstallTrust.signature(in: files),
              signature.keyID == LoomPluginInstallTrust.publisherKeyID,
              let signer = try? verify(signature, digest),
              let manifestBytes = files["plugin.json"], manifestBytes.count <= LoomPluginPackage.maxSource else {
            throw LoomPluginInstallFailure.repositoryPackage
        }
        let manifest = try LoomPluginMetadata.decode(LoomPluginManifest.self, from: manifestBytes)
        guard manifest.id == entry.id, manifest.version == entry.version,
              manifest.name == entry.name, manifest.author == entry.author else {
            throw LoomPluginInstallFailure.repositoryPackage
        }
        return try LoomPluginPackage(files: files, verifier: { _, _ in signer }, compile: compile, importModel: importModel, decodeAudio: decodeAudio)
    }

    static func indexSignatureInput(_ payload: Data) -> Data {
        Data("LoomPluginRepositoryIndex1\0".utf8) + payload
    }

    package static func signedIndex(_ entries: [Entry], sign: (Data) throws -> LoomPluginSignature) throws -> Data {
        guard entries.count <= 2048, Set(entries.map(\.id)).count == entries.count else {
            throw LoomPluginError.invalid("The index holds up to 2048 plugins, one entry per id")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(Index(format: 1, entries: entries.sorted { $0.id < $1.id }))
        let data = try encoder.encode(Envelope(payload: payload, signature: sign(indexSignatureInput(payload))))
        guard data.count <= indexLimit else { throw LoomPluginError.budget("The index is over \(indexLimit >> 10) KiB") }
        return data
    }

    package func decodeIndex(_ data: Data) throws -> [Entry] {
        guard data.count <= Self.indexLimit,
              let signed = try? LoomPluginMetadata.decode(Envelope.self, from: data),
              signed.signature.keyID == LoomPluginInstallTrust.publisherKeyID,
              (try? verify(signed.signature, Self.indexSignatureInput(signed.payload))) != nil,
              let index = try? LoomPluginMetadata.decode(Index.self, from: signed.payload), index.format == 1,
              index.entries.count <= 2048, Set(index.entries.map(\.id)).count == index.entries.count,
              index.entries.allSatisfy({ Self.validID($0.id) && LoomPluginManifest.display($0.name, limit: 100) &&
                  LoomPluginManifest.display($0.author, limit: 100) && $0.digest.utf8.count == 64 &&
                  $0.digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }) else {
            throw LoomPluginInstallFailure.repositorySignature
        }
        return index.entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func validID(_ id: String) -> Bool {
        let labels = id.split(separator: ".", omittingEmptySubsequences: false)
        return id.utf8.count <= 100 && labels.count >= 2 && labels.allSatisfy { LoomPluginManifest.identifier(String($0)) }
    }
}
