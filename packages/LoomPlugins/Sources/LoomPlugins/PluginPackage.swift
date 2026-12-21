import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import LoomAssetWire
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomTelegramAddons
import LoomAudioPayload
import LoomModelPayload
import LoomUI

public struct LoomPluginSignature: Codable {
    public let keyID: String
    public let signature: Data

    public init(keyID: String, signature: Data) { self.keyID = keyID; self.signature = signature }
}

public struct LoomPluginPackage {
    public typealias Compile = (_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> Document
    public typealias VerifySignature = (LoomPluginSignature, Data) throws -> String
    public typealias ImportModel = (_ data: Data, _ fileExtension: String, _ sha256: String) throws -> Data
    public typealias DecodeAudio = (_ data: Data, _ fileExtension: String, _ sha256: String) throws -> Data

    public static var isolatedModelImporter: ImportModel?
    public static var isolatedAudioDecoder: DecodeAudio?

    public let manifest: LoomPluginManifest
    public let digest: String
    public let trust: LoomTrust
    public let signer: String?
    let signature: LoomPluginSignature?
    public let files: [String: Data]
    public let importedModels: [String: Data]
    public private(set) var importedSounds: [String: Data]
    private let localizations: [String: [String: String]]
    private let documentBinaries: [String: Data]

    public var budget: LoomPluginBudget { .engine(manifest.minimumEngineVersion) }

    func overruns(_ limits: LoomPluginBudget) -> [String] {
        var found: [String] = []
        func check(_ value: Int, _ limit: Int, _ label: String) { if value > limit { found.append("\(value) \(label) (\(limit))") } }
        let sourceFiles = files.filter { !$0.key.hasPrefix("assets/") && $0.key != "signature.json" }
        if let (path, data) = sourceFiles.sorted(by: { $0.key < $1.key }).first(where: { $0.value.count > limits.sourceBytes }) {
            found.append("\(path) at \(data.count) bytes (\(limits.sourceBytes) per source file)")
        }
        check(files.values.reduce(0) { $0 + $1.count }, limits.packageBytes, "bytes in the package")
        check(files.keys.filter(Self.isModelAsset).count, limits.modelAssets, "3D models")
        for (name, payload) in importedModels.sorted(by: { $0.key < $1.key }) {
            if let clips = try? ModelPreviewPayload.decode(payload, limits: .plugin).animations.count {
                check(clips, limits.modelClips, "animation clips in \(name)")
            }
        }
        if let hashes = manifest.assetHashes { check(hashes.count, limits.assetHashes, "assetHashes entries") }
        let sounds = files.filter { Self.isAudioAsset($0.key) }
        check(sounds.count, limits.audioAssets, "sounds")
        check(sounds.values.reduce(0) { $0 + $1.count }, limits.audioBytes, "bytes of sounds")
        check(importedSounds.values.reduce(0) { $0 + $1.count }, limits.decodedAudioBytes, "bytes of decoded sounds")
        for (id, binary) in documentBinaries.sorted(by: { $0.key < $1.key }) {
            check(binary.count, limits.documentBytes, "compiled bytes in \(id)")
            if let doc = try? Document(data: binary), let overrun = limits.overrun(doc) { found.append("\(overrun) in \(id)") }
        }
        return found
    }

    public static let maxArchive = LoomAssetArchivePayload.maximumInputBytes
    static let maxFiles = LoomAssetArchivePayload.maximumFiles
    static let maxSignature = LoomAssetArchivePayload.maximumSignatureBytes
    static let maxSource = LoomAssetArchivePayload.maximumSourceBytes
    public static let modelAssetExtensions = ModelPreviewLimits.pluginExtensions
    public static let maxModelAssetBytes = Int(ModelPreviewLimits.plugin.maxFileSize)
    public static let maxTotalModelAssetBytes = 6 * 1024 * 1024
    public static let maxImportedModelPayloadBytes = ModelPreviewLimits.plugin.maxPayloadBytes
    public static let maxTotalImportedModelPayloadBytes = 32 * 1024 * 1024
    public static let audioAssetExtensions = LoomAudioContainer.pluginExtensions
    public static let maxAudioAssetBytes = LoomAudioLimits.plugin.maxFileBytes
    public static let maxImportedAudioPayloadBytes = LoomAudioLimits.plugin.maxPayloadBytes

    public static func compileIsolated(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> Document {
        guard LoomCompilerClient.isServiceBundled else { throw LoomPluginError.unavailable("Loom compiler service is missing") }
        return try LoomCompilerClient.shared.compilePlugin(source, sourceID: sourceID, modules: modules)
    }

    public static func compileIsolatedReportingWarnings(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> (Document, [String]) {
        guard LoomCompilerClient.isServiceBundled else { throw LoomPluginError.unavailable("Loom compiler service is missing") }
        let result = try LoomCompilerClient.shared.compilePluginReportingWarnings(source, sourceID: sourceID, modules: modules)
        return (result.document, result.warnings.map { "\(sourceID):\($0.line):\($0.column): \($0.message)" })
    }

    public static func compileMessageIsolated(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> Document {
        guard LoomCompilerClient.isServiceBundled else { throw LoomPluginError.unavailable("Loom compiler service is missing") }
        return try LoomCompilerClient.shared.compileWidget(source, sourceID: sourceID, modules: modules).document
    }

    static let addonPrelude = try? LoomCompiler.PreparedPrelude(LoomAddonPrelude.source)

    public static func compileInProcess(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> Document {
        try compileInProcess(source, sourceID, modules, libraries: LoomPluginLibraries.declarations(), trust: .user)
    }

    private static func compileInProcess(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver,
                                         libraries: LoomLibraries, trust: LoomTrust) throws -> Document {
        guard let prelude = addonPrelude else {
            return try LoomCompiler.compile(source, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID)
        }
        return try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID)
    }

    package static func largeStackCompiler(fallback: Error) -> Compile {
        { source, sourceID, modules in
            var result: Result<Document, Error> = .failure(fallback)
            let done = DispatchSemaphore(value: 0)
            let thread = Thread {
                result = Result { try compileInProcess(source, sourceID, modules) }
                done.signal()
            }
            thread.stackSize = 64 * 1024 * 1024
            thread.start()
            done.wait()
            return try result.get()
        }
    }

    public static func compileAppInProcess(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> Document {
        guard LoomPluginRecord.allowsAppTrust else { throw LoomPluginError.denied("App access is available only in Debug builds") }
        return try compileInProcess(source, sourceID, modules, libraries: LoomPluginLibraries.appDeclarations(), trust: .app)
    }

    public static func compileMessageInProcess(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> Document {
        let document = try compileInProcess(source, sourceID, modules, libraries: LoomWidgetProfile.libraries, trust: .untrusted)
        try LoomWidgetProfile.validate(document)
        return document
    }

    public static var messageCompiler: Compile {
        Bundle.main.bundleURL.pathExtension == "app" ? compileMessageIsolated : compileMessageInProcess
    }

    package static func readFiles(_ folder: URL) throws -> [String: Data] {
        let root = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw LoomPluginError.invalid("Package folder is unavailable") }
        defer { close(root) }
        var files: [String: Data] = [:]
        var remaining = Self.maxArchive
        var members = 0
        try Self.readFolder(root, path: "", remaining: &remaining, members: &members, files: &files)
        return files
    }

    public init(archive: Data, verifier: VerifySignature? = nil, compile: Compile? = nil, importModel: ImportModel? = nil, decodeAudio: DecodeAudio? = nil) throws {
        try self.init(files: LoomPluginArchive.files(archive), verifier: verifier, compile: compile, importModel: importModel, decodeAudio: decodeAudio)
        let budget = self.budget
        guard archive.count <= budget.packageBytes else {
            throw budget.refusal("The archive is \(archive.count) bytes (limit \(budget.packageBytes))", fitsDoubled: true)
        }
    }

    public init(files: [String: Data], development: Bool = false, verifier: VerifySignature? = nil, compile: Compile? = nil, importModel: ImportModel? = nil, decodeAudio: DecodeAudio? = nil) throws {
        try self.init(files: files, development: development, verifier: verifier, compile: compile, importModel: importModel, decodeAudio: decodeAudio, installed: false)
    }

    public init(developmentFiles files: [String: Data], trust: LoomTrust) throws {
        guard trust == .user || trust == .app else { throw LoomPluginError.denied("Unsupported plugin trust") }
        try self.init(files: files, development: true, verifier: nil, compile: trust == .app ? Self.compileAppInProcess : nil,
                      importModel: nil, installed: false, trust: trust)
    }

    init(files: [String: Data], development: Bool, verifier: VerifySignature?, compile: Compile?, importModel: ImportModel?, decodeAudio: DecodeAudio? = nil, installed: Bool, trust: LoomTrust = .user) throws {
        guard trust == .user || (trust == .app && development && LoomPluginRecord.allowsAppTrust) else {
            throw LoomPluginError.denied("App access is only for Loom Developer projects in Debug builds")
        }
        guard (1...Self.maxFiles).contains(files.count),
              files.values.reduce(0, { $0 + $1.count }) <= Self.maxArchive,
              files.keys.allSatisfy(Self.allowedPath),
              Set(files.keys.map { $0.lowercased() }).count == files.count,
              let data = files["plugin.json"], data.count <= Self.maxSource else {
            throw LoomPluginError.invalid("Invalid package members or package exceeds its size limit")
        }
        try LoomPluginMetadata.require(Self.metadataInputs(files, signed: !development && verifier != nil))
        let manifest = try LoomPluginMetadata.decode(LoomPluginManifest.self, from: data, installed: installed)
        try manifest.validate()
        let budget = LoomPluginBudget.engine(manifest.minimumEngineVersion)
        try budget.admit(files: files)
        var localizations: [String: [String: String]] = [:]
        for (path, data) in files where path.hasPrefix("l10n/") && data.count <= Self.maxSource {
            let table: [String: String]
            do {
                table = try LoomPluginMetadata.decode([String: String].self, from: data)
            } catch let error as LoomCompilation.Failure where error.transient {
                throw error
            } catch let error as LoomPluginMetadataPending {
                throw error
            } catch {
                continue
            }
            localizations[path] = table
            for permission in manifest.permissions {
                if let reason = table[permission.reasonKey], !LoomPluginManifest.display(reason, limit: 400) {
                    throw LoomPluginError.invalid("Permission \(permission.id) needs a non-empty reason of at most 400 bytes in \(path)")
                }
            }
        }
        let digest = Self.hash(files)
        let hasPackageIntegrity = files["integrity.sha256"] != nil
        if let expected = files["integrity.sha256"] {
            guard expected == Data((digest + "\n").utf8) || expected == Data(digest.utf8) else {
                throw LoomPluginError.invalid("Package integrity check failed")
            }
        }
        if let assetHashes = manifest.assetHashes {
            for (path, expectedHash) in assetHashes.sorted(by: { $0.key < $1.key }) {
                guard let assetData = files[path], Self.sha256Hex(assetData) == expectedHash else {
                    throw LoomPluginError.invalid("Asset integrity check failed for \(path)")
                }
            }
        }
        let signer: String?
        let signature: LoomPluginSignature?
        if let signed = files["signature.json"] {
            guard !development, let verifier, signed.count <= Self.maxSignature,
                  let digestBytes = LoomPluginArchive.digestBytes(digest) else {
                throw LoomPluginError.denied("No trusted verifier is available for this signature")
            }
            let decoded = try LoomPluginMetadata.decode(LoomPluginSignature.self, from: signed)
            signer = try verifier(decoded, digestBytes)
            guard let signer, LoomPluginManifest.display(signer, limit: 200) else {
                throw LoomPluginError.denied("Signature verifier returned an invalid publisher identity")
            }
            signature = decoded
        } else {
            signer = nil
            signature = nil
        }
        let imported = try Self.importModels(files: files, manifest: manifest, budget: budget, hasPackageIntegrity: hasPackageIntegrity, importModel: importModel)
        let sounds = try Self.importSounds(files: files, manifest: manifest, budget: budget, hasPackageIntegrity: hasPackageIntegrity, decode: decodeAudio)
        var compiled: [String: Data] = [:], invocable = Set<String>()
        let compiler = compile ?? (Bundle.main.bundleURL.pathExtension == "app" ? Self.compileIsolated : Self.compileInProcess)
        let backgroundDocs = Set(manifest.extensions.filter { $0.point.background }.map(\.document))
        let messageDocs = Self.messageDocuments(manifest)
        let resolver = Self.moduleResolver(
            files: files, fallbackImporter: "",
            invalidPath: { LoomPluginError.invalid("Invalid module path") },
            missing: { _ in LoomPluginError.invalid("Module is outside the package documents") },
            decode: Self.source
        )
        for (id, path) in manifest.documents.sorted(by: { $0.key < $1.key }) {
            guard let source = Self.source(files[path]) else { throw LoomPluginError.invalid("Missing or invalid source \(path)") }
            let message = messageDocs.contains(id)
            let binary: Data
            do {
                binary = try (message ? Self.messageCompiler : compiler)(source, path, resolver).encoded()
            } catch let error as CompileError {
                throw LoomPluginError.invalid("\(path):\(error.line):\(error.column): \(error.message)")
            } catch let error as LoomCompilation.Failure {
                if installed && error.transient { throw error }
                throw LoomPluginError.invalid("\(path):\(error.line):\(error.column): \(error.message)")
            }
            if message {
                guard binary.count <= LoomWidgetProfile.maximumDocumentBytes else { throw LoomPluginError.budget("Compiled message document exceeds \(LoomWidgetProfile.maximumDocumentBytes >> 10) KiB") }
            } else if binary.count > budget.documentBytes {
                throw budget.refusal("\(path) compiles to \(binary.count) bytes (limit \(budget.documentBytes))", fitsDoubled: binary.count <= LoomPluginBudget.doubled.documentBytes)
            }
            let doc = try Document(data: binary)
            if message {
                do { try LoomWidgetProfile.validate(doc) }
                catch let error as LoomCompilation.Failure { throw LoomPluginError.denied("\(path): \(error.message)") }
            } else {
                try LoomPluginRuntime.validate(doc, manifest: manifest, documentID: id, trust: trust)
            }
            if backgroundDocs.contains(id), doc.handlers.contains(where: { $0.name == "invoke" && $0.parameters == 1 }) { invocable.insert(id) }
            compiled[id] = binary
        }
        guard backgroundDocs == invocable else { throw LoomPluginError.invalid("Background extensions require on invoke(context)") }
        self.manifest = manifest; self.digest = digest; self.signer = signer; self.signature = signature
        self.files = files; self.importedModels = imported; self.importedSounds = sounds
        self.localizations = localizations; self.documentBinaries = compiled; self.trust = trust
    }

    static func moduleResolver(files: [String: Data], fallbackImporter: String,
                               invalidPath: @escaping () -> Error, missing: @escaping (String) -> Error,
                               decode: @escaping (Data?) -> String? = { $0.flatMap { String(data: $0, encoding: .utf8) } }) -> LoomModuleResolver {
        { path, importer in
            guard !path.hasPrefix("/"), path.utf8.count <= 200, !path.contains("\\") else { throw invalidPath() }
            let base = (importer ?? fallbackImporter).split(separator: "/").dropLast().joined(separator: "/")
            let member = String((("/" + base + "/" + path) as NSString).standardizingPath.dropFirst())
            guard member.hasPrefix("documents/"), member.hasSuffix(".loom"), let text = decode(files[member]) else { throw missing(path) }
            return LoomModuleSource(id: member, text: text)
        }
    }

    public static func messageDocuments(_ manifest: LoomPluginManifest) -> Set<String> {
        let message = Set(manifest.extensions.filter { $0.point == .message }.map(\.document))
        return message.subtracting(manifest.extensions.filter { $0.point != .message }.map(\.document))
    }

    public func document(_ id: String) -> Document? {
        documentBinaries[id].flatMap { try? Document(data: $0) }
    }

    static func localization(from data: Data) -> [String: String]? {
        guard data.count <= maxSource else { return nil }
        return try? LoomPluginMetadata.decode([String: String].self, from: data)
    }

    public static func metadataInputs(_ files: [String: Data], signed: Bool = false) -> [Data] {
        var inputs = files["plugin.json"].map { [$0] } ?? []
        inputs += files.filter { $0.key.hasPrefix("l10n/") && $0.value.count <= maxSource }.sorted { $0.key < $1.key }.map(\.value)
        if signed, let signature = files["signature.json"], signature.count <= maxSignature { inputs.append(signature) }
        return inputs
    }

    func localizedTable(locale: Locale) -> [String: String] {
        Self.localizedTable(localizations, locale: locale)
    }

    static func localizedTable(files: [String: Data], locale: Locale) -> [String: String] {
        localizedTable(files.filter { $0.key.hasPrefix("l10n/") }.compactMapValues(localization(from:)), locale: locale)
    }

    static func localizedTable(_ tables: [String: [String: String]], locale: Locale) -> [String: String] {
        let language = locale.identifier.replacingOccurrences(of: "_", with: "-")
        var strings: [String: String] = [:]
        for key in ["en", String(language.split(separator: "-").first ?? ""), language] {
            if let entries = tables["l10n/\(key).json"] {
                strings.merge(entries) { _, new in new }
            }
        }
        return strings
    }

    func permissionReasons(locale: Locale) -> [String: String] {
        let table = localizedTable(locale: locale)
        return Dictionary(uniqueKeysWithValues: manifest.permissions.map { ($0.id, table[$0.reasonKey] ?? $0.reason) })
    }

    @available(macOS 10.15, *)
    public static func ed25519(keys: [String: Curve25519.Signing.PublicKey]) -> VerifySignature {
        { signature, digest in
            guard let key = keys[signature.keyID], key.isValidSignature(signature.signature, for: digest) else {
                throw LoomPluginError.denied("Package signature is invalid or the publisher is unknown")
            }
            return signerID(key)
        }
    }

    @available(macOS 10.15, *)
    static func signerID(_ key: Curve25519.Signing.PublicKey) -> String {
        sha256Hex(key.rawRepresentation)
    }

    public static func hash(_ files: [String: Data]) -> String {
        if #available(macOS 10.15, *) {
            var hash = SHA256()
            writeHashInput(files) { hash.update(data: $0) }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
        return commonCryptoHash(files)
    }

    static func commonCryptoHash(_ files: [String: Data]) -> String {
        var hash = CommonCryptoSHA256()
        writeHashInput(files) { hash.update($0) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func writeHashInput(_ files: [String: Data], append: (Data) -> Void) {
        func appendLength(_ size: Int) {
            let count = UInt64(size)
            append(Data((0..<8).reversed().map { UInt8(truncatingIfNeeded: count >> ($0 * 8)) }))
        }
        append(Data("LoomPluginPackage1\0".utf8))
        for name in files.keys.sorted() where name != "integrity.sha256" && name != "signature.json" {
            guard let file = files[name] else { continue }
            appendLength(name.utf8.count)
            append(Data(name.utf8))
            appendLength(file.count)
            append(file)
        }
    }

    static func readRegularFile(at url: URL, size: ClosedRange<Int>, openingError: String, sizeError: String) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw LoomPluginError.invalid(openingError) }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              size.contains(Int(info.st_size)) else { throw LoomPluginError.invalid(sizeError) }
        return try readFile(descriptor, size: Int(info.st_size))
    }

    static func readFile(_ descriptor: Int32, size: Int) throws -> Data {
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        var data = Data(capacity: size)
        while data.count <= size {
            let limit = min(1 << 20, size - data.count + 1)
            let chunk: Data
            if #available(macOS 10.15.4, *) {
                chunk = try file.read(upToCount: limit) ?? Data()
            } else {
                chunk = file.readData(ofLength: limit)
            }
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        guard data.count == size else { throw LoomPluginError.invalid("Package changed while reading") }
        return data
    }

    public static func sha256Hex(_ data: Data) -> String {
        if #available(macOS 10.15, *) {
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        return commonCryptoSHA256Hex(data)
    }

    static func commonCryptoSHA256Hex(_ data: Data) -> String {
        var hash = CommonCryptoSHA256()
        hash.update(data)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func hasAssetExtension(_ path: String, in extensions: Set<String>) -> Bool {
        path.hasPrefix("assets/") && extensions.contains((path as NSString).pathExtension)
    }

    static func isModelAsset(_ path: String) -> Bool { hasAssetExtension(path, in: modelAssetExtensions) }
    static func isAudioAsset(_ path: String) -> Bool { hasAssetExtension(path, in: audioAssetExtensions) }

    mutating func replaceImportedSounds(_ sounds: [String: Data]) {
        guard Set(sounds.keys) == Set(importedSounds.keys),
              sounds.allSatisfy({ importedSounds[$0.key]?.count == $0.value.count }) else { return }
        importedSounds = sounds
    }

    private struct VerifiedAsset { let path: String; let data: Data; let ext: String; let hash: String }

    private static func collectAssets(
        files: [String: Data], manifest: LoomPluginManifest, hasPackageIntegrity: Bool,
        match: (String) -> Bool, permission: String, permissionError: String,
        maxCount: Int, countError: (Int) -> Error, maxFileBytes: Int,
        label: String, checkTotal: (Int) throws -> Void, checkBytes: (Data, String, String) throws -> Void
    ) throws -> [VerifiedAsset] {
        let paths = files.keys.filter(match).sorted()
        guard !paths.isEmpty else { return [] }
        guard manifest.requestedGrants.contains(permission) else { throw LoomPluginError.denied(permissionError) }
        guard paths.count <= maxCount else { throw countError(paths.count) }
        var totalRaw = 0
        return try paths.map { path in
            guard let data = files[path], !data.isEmpty else { throw LoomPluginError.invalid("Empty \(label) \(path)") }
            guard data.count <= maxFileBytes else { throw LoomPluginError.budget("\(label.prefix(1).uppercased() + label.dropFirst()) \(path) exceeds size limit") }
            totalRaw += data.count
            try checkTotal(totalRaw)
            let hash = manifest.assetHashes?[path]
            guard hash != nil || hasPackageIntegrity else { throw LoomPluginError.invalid("\(label.prefix(1).uppercased() + label.dropFirst()) \(path) requires an integrity hash") }
            let ext = (path as NSString).pathExtension
            try checkBytes(data, ext, path)
            return VerifiedAsset(path: path, data: data, ext: ext, hash: hash ?? sha256Hex(data))
        }
    }

    private static func importModels(files: [String: Data], manifest: LoomPluginManifest, budget: LoomPluginBudget,
                                     hasPackageIntegrity: Bool, importModel: ImportModel?) throws -> [String: Data] {
        let assets = try collectAssets(
            files: files, manifest: manifest, hasPackageIntegrity: hasPackageIntegrity,
            match: isModelAsset, permission: LoomPluginManifest.modelAssetsPermission,
            permissionError: "Declare assets.3d to bundle 3D models", maxCount: budget.modelAssets,
            countError: { budget.refusal("The package has \($0) 3D models (limit \(budget.modelAssets))", fitsDoubled: $0 <= LoomPluginBudget.doubled.modelAssets) },
            maxFileBytes: maxModelAssetBytes, label: "3D model asset",
            checkTotal: { guard $0 <= maxTotalModelAssetBytes else { throw LoomPluginError.budget("Total 3D model assets exceed size limit") } },
            checkBytes: { data, ext, path in
                guard isSafeModelBytes(data, extension: ext) else { throw LoomPluginError.invalid("3D model asset \(path) contains invalid or executable content") }
            }
        )
        guard !assets.isEmpty else { return [:] }
        guard let importer = importModel ?? isolatedModelImporter else { throw LoomPluginError.unavailable("3D model import service is unavailable") }
        var imported: [String: Data] = [:], totalBytes = 0
        for asset in assets {
            let payloadData = try importer(asset.data, asset.ext, asset.hash)
            guard payloadData.count <= maxImportedModelPayloadBytes else { throw LoomPluginError.budget("Imported 3D payload for \(asset.path) exceeds size limit") }
            totalBytes += payloadData.count
            guard totalBytes <= maxTotalImportedModelPayloadBytes else { throw LoomPluginError.budget("Total imported 3D payloads exceed size limit") }
            let clips: Int
            do { clips = try ModelPreviewPayload.decode(payloadData, limits: .plugin).animations.count }
            catch ModelPreviewPayloadError.limitExceeded { throw LoomPluginError.budget("Imported 3D model \(asset.path) exceeds complexity limits") }
            catch { throw LoomPluginError.invalid("Imported 3D payload for \(asset.path) is invalid") }
            guard clips <= budget.modelClips else {
                throw budget.refusal("3D model \(asset.path) has \(clips) animation clips (limit \(budget.modelClips))", fitsDoubled: true)
            }
            imported[String(asset.path.dropFirst("assets/".count))] = payloadData
        }
        return imported
    }

    static func importSounds(files: [String: Data], manifest: LoomPluginManifest, budget: LoomPluginBudget, hasPackageIntegrity: Bool, decode: DecodeAudio?) throws -> [String: Data] {
        let assets = try collectAssets(
            files: files, manifest: manifest, hasPackageIntegrity: hasPackageIntegrity,
            match: isAudioAsset, permission: LoomPluginManifest.audioPermission,
            permissionError: "Declare audio to bundle sounds", maxCount: budget.audioAssets,
            countError: { budget.refusal("The package has \($0) sounds (limit \(budget.audioAssets))", fitsDoubled: $0 <= LoomPluginBudget.doubled.audioAssets) },
            maxFileBytes: maxAudioAssetBytes, label: "sound",
            checkTotal: { guard $0 <= budget.audioBytes else { throw budget.refusal("Sounds take \($0) bytes (limit \(budget.audioBytes))", fitsDoubled: $0 <= LoomPluginBudget.doubled.audioBytes) } },
            checkBytes: { data, ext, path in
                guard !LoomAudioContainer.looksExecutable(data), LoomAudioContainer.matches(data, fileExtension: ext) else {
                    throw LoomPluginError.invalid("Sound \(path) is not a valid \(ext) file")
                }
            }
        )
        guard !assets.isEmpty else { return [:] }
        guard let decoder = decode ?? isolatedAudioDecoder else { throw LoomPluginError.unavailable("Audio decode service is unavailable") }
        var result: [String: Data] = [:], totalPayload = 0
        for asset in assets {
            let payload: Data
            do { payload = try decoder(asset.data, asset.ext, asset.hash) }
            catch let error as LoomPluginError { throw error }
            catch { throw LoomPluginError.invalid("Sound \(asset.path) could not be decoded") }
            guard payload.count <= maxImportedAudioPayloadBytes else { throw LoomPluginError.budget("Decoded sound \(asset.path) exceeds size limit") }
            totalPayload += payload.count
            guard totalPayload <= budget.decodedAudioBytes else {
                throw budget.refusal("Decoded sounds take \(totalPayload) bytes (limit \(budget.decodedAudioBytes))", fitsDoubled: totalPayload <= LoomPluginBudget.doubled.decodedAudioBytes)
            }
            do { try LoomAudioPayload.validateEncoded(payload, limits: .plugin) }
            catch LoomAudioPayloadError.limitExceeded { throw LoomPluginError.budget("Sound \(asset.path) exceeds the duration limit") }
            catch { throw LoomPluginError.invalid("Decoded sound \(asset.path) is invalid") }
            result[String(asset.path.dropFirst("assets/".count))] = payload
        }
        return result
    }

    static func isSafeModelBytes(_ data: Data, extension ext: String) -> Bool {
        guard data.count >= 4 else { return false }
        let b0 = data[data.startIndex]
        let b1 = data[data.startIndex + 1]
        let b2 = data[data.startIndex + 2]
        let b3 = data[data.startIndex + 3]
        let magicBE = (UInt32(b0) << 24) | (UInt32(b1) << 16) | (UInt32(b2) << 8) | UInt32(b3)
        let forbiddenMagics: Set<UInt32> = [
            0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe,
            0xcafebabe, 0xbebafeca, 0x7f454c46, 0x4c4f4f4d, 0x4d544c42
        ]
        if forbiddenMagics.contains(magicBE) { return false }
        if b0 == 0x23 && b1 == 0x21 { return false }
        switch ext {
        case "usdz":
            return b0 == 0x50 && b1 == 0x4b && b2 == 0x03 && b3 == 0x04
        case "obj":
            return !data.contains(0)
        case "glb":
            return magicBE == 0x676C_5446 && data.count >= 12 && data[data.startIndex + 4] == 2
        case "gltf":
            guard !data.contains(0) else { return false }
            return data.first(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D && $0 != 0xEF && $0 != 0xBB && $0 != 0xBF }) == 0x7B
        default:
            return false
        }
    }

    static func allowedPath(_ path: String) -> Bool {
        guard LoomPluginManifest.path(path) else { return false }
        if ["plugin.json", "integrity.sha256", "signature.json"].contains(path) { return true }
        let ext = (path as NSString).pathExtension
        if path.hasPrefix("documents/") { return ext == "loom" }
        if path.hasPrefix("assets/") { return ["png", "jpg", "jpeg"].contains(ext) || modelAssetExtensions.contains(ext) || audioAssetExtensions.contains(ext) }
        return path.hasPrefix("l10n/") && ext == "json"
    }

    private static func source(_ data: Data?) -> String? {
        guard let data, data.count <= maxSource else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func readFolder(_ fd: Int32, path: String, remaining: inout Int, members: inout Int, files: inout [String: Data]) throws {
        let duplicate = dup(fd)
        guard duplicate >= 0 else { throw LoomPluginError.invalid("Cannot read package folder") }
        guard let directory = fdopendir(duplicate) else {
            close(duplicate)
            throw LoomPluginError.invalid("Cannot read package folder")
        }
        defer { closedir(directory) }
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 { throw LoomPluginError.invalid("Cannot enumerate package folder") }
                return
            }
            let name = directoryEntryName(&entry.pointee)
            if name == "." || name == ".." || name == ".DS_Store" || name == ".git" { continue }
            members += 1
            guard let name, members <= maxFiles + 16 else { throw LoomPluginError.invalid("Package folder has too many or invalid entries") }
            let relative = path + name
            guard LoomPluginManifest.path(relative), relative.split(separator: "/").count <= 12 else {
                throw LoomPluginError.invalid("Invalid package member \(relative)")
            }
            let child = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard child >= 0 else { throw LoomPluginError.invalid("Cannot open package member \(relative)") }
            defer { close(child) }
            var info = stat()
            guard fstat(child, &info) == 0 else { throw LoomPluginError.invalid("Cannot stat package member") }
            if info.st_mode & S_IFMT == S_IFDIR {
                guard relative.contains("/") || ["documents", "assets", "l10n"].contains(relative) else {
                    throw LoomPluginError.invalid("Unexpected package directory")
                }
                try readFolder(child, path: relative + "/", remaining: &remaining, members: &members, files: &files)
                continue
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                  info.st_size >= 0, info.st_size <= remaining, allowedPath(relative) else {
                throw LoomPluginError.invalid("Unsupported package member \(relative)")
            }
            let bytes = try readFile(child, size: Int(info.st_size))
            remaining -= bytes.count
            files[relative] = bytes
        }
    }

    static func directoryEntryName(_ entry: inout dirent) -> String? {
        let length = Int(entry.d_namlen)
        guard length < MemoryLayout.size(ofValue: entry.d_name) else { return nil }
        var bytes = [CChar](repeating: 0, count: length + 1)
        memcpy(&bytes, &entry.d_name, length)
        return String(validatingUTF8: bytes)
    }
}

struct CommonCryptoSHA256 {
    private static let chunkSize = 4096
    private var context = CC_SHA256_CTX()
    private var chunk = [UInt8](repeating: 0, count: CommonCryptoSHA256.chunkSize)

    init() {
        CC_SHA256_Init(&context)
    }

    mutating func update(_ data: Data) {
        var offset = data.startIndex
        while offset < data.endIndex {
            let end = min(offset + chunk.count, data.endIndex)
            data.copyBytes(to: &chunk, from: offset ..< end)
            _ = CC_SHA256_Update(&context, chunk, CC_LONG(end - offset))
            offset = end
        }
    }

    mutating func finalize() -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256_Final(&digest, &context)
        return digest
    }
}
