import AudioDecodeCore
import AudioDecodeServer
import CryptoKit
import Foundation
import LoomAssetServer
import LoomCore
import LoomGLTF
import LoomModelPayload
@_spi(LoomPluginTools) import LoomPlugins

public struct LoomPluginPublishFailure: LocalizedError {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

@available(macOS 10.15, *)
public struct LoomPluginPublisher {
    public struct Report: Equatable {
        public var published: [String] = []
        public var unchanged: [String] = []
        public var substitutions: [String] = []
        public var warnings: [String] = []
        public var indexWritten = false
        public var indexEntries: [String] = []
    }

    public static let privateKeyFile = "ed25519_private_key.txt"
    public static let publicKeyFile = "ed25519_public_key.txt"
    static let placeholderName = "[A-Z][A-Z0-9_]*"

    private struct Published {
        let entry: LoomPluginRepository.Entry
        let archive: Data
    }

    private struct Planned {
        let entry: LoomPluginRepository.Entry
        let archive: Data
        let path: String
    }

    public let root: URL
    private let key: Curve25519.Signing.PrivateKey
    private let secrets: [String: String]
    private let compile: LoomPluginPackage.Compile
    private let importModel: LoomPluginPackage.ImportModel = Self.importModel
    private let decodeAudio: LoomPluginPackage.DecodeAudio = Self.decodeAudio
    private let repository: LoomPluginRepository

    public init(repository root: URL, key: Curve25519.Signing.PrivateKey, secrets: [String: String] = [:],
                compile: LoomPluginPackage.Compile? = nil) {
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
        self.root = root.standardizedFileURL
        self.key = key
        self.secrets = secrets
        self.compile = compile ?? Self.compileOnLargeStack
        let local = self.root
        repository = LoomPluginRepository(base: URL(string: "https://repository.example.com")!,
                                          verify: LoomPluginPackage.ed25519(keys: [LoomPluginInstallTrust.publisherKeyID: key.publicKey])) { url, limit, complete in
            complete(Result {
                let data = try Self.read(local.appendingPathComponent(String(url.path.dropFirst())), limit: limit)
                return data
            })
            return {}
        }
    }

    public static func keygen(_ directory: URL) throws -> String {
        let privateURL = directory.appendingPathComponent(privateKeyFile)
        guard !FileManager.default.fileExists(atPath: privateURL.path) else {
            throw LoomPluginPublishFailure("\(privateURL.path) already exists; a publisher key is never replaced in place")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let key = Curve25519.Signing.PrivateKey()
        guard FileManager.default.createFile(atPath: privateURL.path, contents: Data((key.rawRepresentation.base64EncodedString() + "\n").utf8),
                                             attributes: [.posixPermissions: 0o600]) else {
            throw LoomPluginPublishFailure("Cannot write \(privateURL.path)")
        }
        let publicText = key.publicKey.rawRepresentation.base64EncodedString()
        try Data((publicText + "\n").utf8).write(to: directory.appendingPathComponent(publicKeyFile))
        return publicText
    }

    public static func privateKey(at url: URL) throws -> Curve25519.Signing.PrivateKey {
        let text = String(decoding: try read(url, limit: 4096), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(base64Encoded: text), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
            throw LoomPluginPublishFailure("\(url.path) does not hold a base64 raw ed25519 private key")
        }
        return key
    }

    public static func secrets(at url: URL) throws -> [String: String] {
        let text = String(decoding: try read(url, limit: 64 * 1024), as: UTF8.self)
        var result: [String: String] = [:]
        for (number, rawLine) in text.components(separatedBy: .newlines).enumerated() {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst("export ".count)) }
            guard let equals = line.firstIndex(of: "=") else {
                throw LoomPluginPublishFailure("\(url.lastPathComponent):\(number + 1): expected NAME=value")
            }
            let name = line[..<equals].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
                value = String(value.dropFirst().dropLast())
            }
            guard name.range(of: "^\(placeholderName)$", options: .regularExpression) != nil else {
                throw LoomPluginPublishFailure("\(url.lastPathComponent):\(number + 1): names are UPPER_SNAKE_CASE")
            }
            guard !value.isEmpty, !value.unicodeScalars.contains(where: { $0.value < 0x20 || $0 == "\"" || $0 == "\\" || $0 == "$" }) else {
                throw LoomPluginPublishFailure("\(url.lastPathComponent):\(number + 1): the value of \(name) is empty or has a quote, backslash, dollar sign or control character")
            }
            result[name] = value
        }
        return result
    }

    public func publish() throws -> Report {
        var report = Report()
        var published = try scanPublished()
        var planned: [Planned] = []
        for id in try children(of: "sources") {
            let folder = root.appendingPathComponent("sources").appendingPathComponent(id)
            var files = try LoomPluginPackage.readFiles(folder)
            files = try substitute(files, id: id, report: &report)
            guard let manifestBytes = files["plugin.json"] else { throw LoomPluginPublishFailure("sources/\(id) has no plugin.json") }
            let manifest = try LoomPluginMetadata.decode(LoomPluginManifest.self, from: manifestBytes)
            guard manifest.id == id else { throw LoomPluginPublishFailure("sources/\(id)/plugin.json declares id \(manifest.id); the folder must be named after the id") }
            let label = "\(id) \(manifest.version)"
            let digest = LoomPluginPackage.hash(files)
            let versions = published[id] ?? [:]
            if let existing = versions[manifest.version] {
                guard existing.entry.digest == digest else {
                    throw LoomPluginPublishFailure("sources/\(id) changed, but \(label) is already published and is never rewritten; raise \"version\" in sources/\(id)/plugin.json")
                }
                report.unchanged.append(label)
                continue
            }
            if let latest = versions.keys.max(), latest > manifest.version {
                throw LoomPluginPublishFailure("sources/\(id) is at \(manifest.version), below the published \(latest); raise \"version\" above it")
            }
            let export = try LoomPluginArchive.export(files: files, sign: { digest in
                LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID, signature: try key.signature(for: digest))
            }, verifier: LoomPluginPackage.ed25519(keys: [LoomPluginInstallTrust.publisherKeyID: key.publicKey]), compile: compile,
               importModel: importModel, decodeAudio: decodeAudio)
            let entry = LoomPluginRepository.Entry(id: id, name: manifest.name, author: manifest.author, version: manifest.version, digest: export.digest)
            try LoomPluginEngine.check(repository.package(export.archive, entry: entry, compile: compile, importModel: importModel, decodeAudio: decodeAudio))
            let path = "packages/\(id)/\(manifest.version).loomplugin"
            planned.append(Planned(entry: entry, archive: export.archive, path: path))
            published[id, default: [:]][manifest.version] = Published(entry: entry, archive: export.archive)
            report.published.append(label)
        }
        let entries = published.keys.sorted().compactMap { id in published[id]?.max { $0.key < $1.key }?.value.entry }
        let indexURL = root.appendingPathComponent("index.json")
        let current = (try? Self.read(indexURL, limit: 1024 * 1024)).flatMap { try? repository.decodeIndex($0) }
        let index = try LoomPluginRepository.signedIndex(entries) { input in
            LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID, signature: try key.signature(for: input))
        }
        guard try repository.decodeIndex(index).sorted(by: { $0.id < $1.id }) == entries else {
            throw LoomPluginPublishFailure("The signed index does not read back")
        }
        for item in planned {
            let url = root.appendingPathComponent(item.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try item.archive.write(to: url, options: .withoutOverwriting)
        }
        if current?.sorted(by: { $0.id < $1.id }) != entries {
            try index.write(to: indexURL, options: .atomic)
            report.indexWritten = true
        }
        report.indexEntries = entries.map { "\($0.id) \($0.version)" }
        try verify(entries, report: &report, fresh: Set(planned.map { $0.entry.id }))
        return report
    }

    private func verify(_ expected: [LoomPluginRepository.Entry], report: inout Report, fresh: Set<String>) throws {
        var indexResult: Result<[LoomPluginRepository.Entry], Error>?
        _ = repository.index { indexResult = $0 }
        guard let entries = try indexResult?.get(), entries.sorted(by: { $0.id < $1.id }) == expected else {
            throw LoomPluginPublishFailure("index.json does not verify with the publisher key")
        }
        for entry in entries {
            var archiveResult: Result<Data, Error>?
            _ = repository.archive(entry) { archiveResult = $0 }
            do {
                guard let data = try archiveResult?.get() else { throw LoomPluginPublishFailure("No archive for \(entry.id)") }
                _ = try repository.package(data, entry: entry, compile: compile, importModel: importModel, decodeAudio: decodeAudio)
            } catch {
                guard !fresh.contains(entry.id) else { throw error }
                report.warnings.append("\(entry.id) \(entry.version) no longer installs with this engine: \(error.localizedDescription)")
            }
        }
    }

    private func scanPublished() throws -> [String: [LoomPluginVersion: Published]] {
        let verify = LoomPluginPackage.ed25519(keys: [LoomPluginInstallTrust.publisherKeyID: key.publicKey])
        var result: [String: [LoomPluginVersion: Published]] = [:]
        for id in try children(of: "packages") {
            let folder = "packages/\(id)"
            for name in try children(of: folder) {
                guard name.hasSuffix(".loomplugin"), let version = try? LoomPluginVersion(String(name.dropLast(".loomplugin".count))) else {
                    throw LoomPluginPublishFailure("\(folder)/\(name) is not <major.minor.patch>.loomplugin")
                }
                let archive = try Self.read(root.appendingPathComponent(folder).appendingPathComponent(name), limit: LoomPluginPackage.maxArchive)
                let files = try LoomPluginArchive.files(archive)
                let digest = LoomPluginPackage.hash(files)
                guard let manifestBytes = files["plugin.json"],
                      let manifest = try? LoomPluginMetadata.decode(LoomPluginManifest.self, from: manifestBytes),
                      manifest.id == id, manifest.version == version,
                      let digestBytes = LoomPluginArchive.digestBytes(digest),
                      let signature = try? LoomPluginInstallTrust.signature(in: files),
                      signature.keyID == LoomPluginInstallTrust.publisherKeyID,
                      (try? verify(signature, digestBytes)) != nil else {
                    throw LoomPluginPublishFailure("\(folder)/\(name) is not a \(id) \(version) package signed by this publisher key")
                }
                let entry = LoomPluginRepository.Entry(id: id, name: manifest.name, author: manifest.author, version: version, digest: digest)
                result[id, default: [:]][version] = Published(entry: entry, archive: archive)
            }
        }
        return result
    }

    private func children(of path: String) throws -> [String] {
        let url = root.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: url.path).filter { !$0.hasPrefix(".") }.sorted()
    }

    func substitute(_ files: [String: Data], id: String, report: inout Report) throws -> [String: Data] {
        var result = files
        let pattern = try NSRegularExpression(pattern: "\\$\\{(\(Self.placeholderName))\\}")
        for (path, data) in files.sorted(by: { $0.key < $1.key }) where !path.hasPrefix("assets/") {
            guard let text = String(data: data, encoding: .utf8) else { continue }
            let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
            guard !matches.isEmpty else { continue }
            var output = text
            for match in matches.reversed() {
                guard let whole = Range(match.range, in: text), let nameRange = Range(match.range(at: 1), in: text) else { continue }
                let name = String(text[nameRange])
                guard let value = secrets[name] else {
                    throw LoomPluginPublishFailure("sources/\(id)/\(path) uses ${\(name)}, which the secrets file does not define")
                }
                output.replaceSubrange(whole, with: value)
            }
            let names = Set(matches.compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }).sorted()
            report.substitutions.append("sources/\(id)/\(path): \(names.map { "${\($0)}" }.joined(separator: ", "))")
            result[path] = Data(output.utf8)
        }
        return result
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize, size <= limit else {
            throw LoomPluginPublishFailure("\(url.path) is not a regular file within \(limit) bytes")
        }
        return try Data(contentsOf: url)
    }

    public static func importModel(_ data: Data, _ fileExtension: String, _ sha256: String) throws -> Data {
        let ext = fileExtension.lowercased()
        guard ext == "glb" || ext == "gltf" else {
            throw LoomPluginPublishFailure("Telegram imports .\(ext) models with SceneKit in its sandboxed service; the publisher runs only the glTF importer that service uses, so ship the model as .glb")
        }
        let limits = ModelPreviewLimits.plugin
        guard Int64(data.count) <= limits.maxFileSize else { throw LoomPluginError.budget("The model is over \(limits.maxFileSize) bytes") }
        let payload = try GLTFImporter.payload(from: data, options: GLTFImportOptions(limits: limits))
        try payload.validate(limits: limits)
        let encoded = payload.encoded()
        guard encoded.count <= limits.maxPayloadBytes else { throw LoomPluginError.budget("The imported model is over \(limits.maxPayloadBytes) bytes") }
        return encoded
    }

    public static func decodeAudio(_ data: Data, _ fileExtension: String, _ sha256: String) throws -> Data {
        try AudioDecoder.decode(data, fileExtension: fileExtension, limits: AudioDecodeServiceInterface.limits).encoded()
    }

    static func compileOnLargeStack(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> Document {
        var result: Result<Document, Error> = .failure(LoomPluginPublishFailure("The compiler did not finish"))
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            result = Result { try LoomPluginPackage.compileInProcess(source, sourceID, modules) }
            done.signal()
        }
        thread.stackSize = 64 * 1024 * 1024
        thread.start()
        done.wait()
        return try result.get()
    }
}
