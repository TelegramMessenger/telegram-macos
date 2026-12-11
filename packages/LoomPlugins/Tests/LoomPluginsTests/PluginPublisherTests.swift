import CryptoKit
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomPluginPublishing
import LoomStore
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

@available(macOS 10.15, *)
final class PluginPublisherTests: XCTestCase {
    private let compile: LoomPluginPackage.Compile = { source, id, modules in
        try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id)
    }

    private let pluginID = "org.example.review-network"

    private var fixture: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ReviewNetwork")
    }

    private func temporaryDirectory() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return path
    }

    private func repositoryWithFixture() throws -> URL {
        let root = try temporaryDirectory()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sources"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixture, to: root.appendingPathComponent("sources/\(pluginID)"))
        return root
    }

    private func repository(_ root: URL, key: Curve25519.Signing.PublicKey) -> LoomPluginRepository {
        LoomPluginRepository(base: URL(string: "https://raw.githubusercontent.com/TelegramMessenger/Loom-plugins/main/")!,
                             verify: LoomPluginPackage.ed25519(keys: [LoomPluginInstallTrust.publisherKeyID: key])) { url, limit, done in
            done(Result {
                let data = try Data(contentsOf: root.appendingPathComponent(String(url.path.dropFirst("/TelegramMessenger/Loom-plugins/main/".count))))
                XCTAssertLessThanOrEqual(data.count, limit)
                return data
            })
            return {}
        }
    }

    private func entries(_ repository: LoomPluginRepository) throws -> [LoomPluginRepository.Entry] {
        var result: Result<[LoomPluginRepository.Entry], Error>?
        _ = repository.index { result = $0 }
        return try XCTUnwrap(result).get()
    }

    private func install(_ entry: LoomPluginRepository.Entry, from repository: LoomPluginRepository) throws -> LoomPluginPackage {
        var result: Result<Data, Error>?
        _ = repository.archive(entry) { result = $0 }
        return try repository.package(XCTUnwrap(result).get(), entry: entry, compile: compile)
    }

    private func setVersion(_ version: String, in root: URL) throws {
        let url = root.appendingPathComponent("sources/\(pluginID)/plugin.json")
        let text = try String(contentsOf: url, encoding: .utf8)
        try text.replacingOccurrences(of: #""version": "[0-9.]+""#, with: "\"version\": \"\(version)\"", options: .regularExpression)
            .write(to: url, atomically: true, encoding: .utf8)
    }

    func testTheOfficialRepositoryURLIsAccepted() throws {
        let base = try XCTUnwrap(URL(string: "https://raw.githubusercontent.com/TelegramMessenger/Loom-plugins/main/"))
        XCTAssertNotNil(LoomPluginNetwork.url(base.absoluteString))
        let trust = LoomPluginInstallTrust(publisherKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
        let repository = try XCTUnwrap(LoomPluginRepository(baseURL: base, trust: trust))
        XCTAssertEqual(repository.link(pluginID).absoluteString,
                       "https://raw.githubusercontent.com/TelegramMessenger/Loom-plugins/main/plugins/\(pluginID)")
        XCTAssertEqual(base.appendingPathComponent("index.json").absoluteString,
                       "https://raw.githubusercontent.com/TelegramMessenger/Loom-plugins/main/index.json")
    }

    func testAnEmptyRepositoryGetsASignedEmptyIndex() throws {
        let root = try temporaryDirectory()
        let key = Curve25519.Signing.PrivateKey()
        let report = try LoomPluginPublisher(repository: root, key: key, compile: compile).publish()
        XCTAssertTrue(report.indexWritten)
        XCTAssertEqual(report.published, [])
        XCTAssertEqual(try entries(repository(root, key: key.publicKey)), [])
        XCTAssertThrowsError(try entries(repository(root, key: Curve25519.Signing.PrivateKey().publicKey)))
        let again = try LoomPluginPublisher(repository: root, key: key, compile: compile).publish()
        XCTAssertFalse(again.indexWritten)
    }

    func testPublishedPackagesAndIndexVerifyThroughTheAppRepository() throws {
        let root = try repositoryWithFixture()
        let key = Curve25519.Signing.PrivateKey()
        let report = try LoomPluginPublisher(repository: root, key: key, compile: compile).publish()
        XCTAssertEqual(report.published, ["\(pluginID) 1.0.0"])
        XCTAssertTrue(report.indexWritten)
        let archiveURL = root.appendingPathComponent("packages/\(pluginID)/1.0.0.loomplugin")
        let firstArchive = try Data(contentsOf: archiveURL)
        let firstIndex = try Data(contentsOf: root.appendingPathComponent("index.json"))

        let official = repository(root, key: key.publicKey)
        let listed = try entries(official)
        XCTAssertEqual(listed.map(\.id), [pluginID])
        XCTAssertEqual(listed.first?.version.description, "1.0.0")
        let package = try install(XCTUnwrap(listed.first), from: official)
        XCTAssertEqual(package.manifest.id, pluginID)
        XCTAssertEqual(package.digest, listed.first?.digest)

        let stranger = repository(root, key: Curve25519.Signing.PrivateKey().publicKey)
        XCTAssertThrowsError(try entries(stranger))
        XCTAssertThrowsError(try install(XCTUnwrap(listed.first), from: stranger))

        var files = try LoomPluginArchive.files(firstArchive)
        files["documents/main.loom"]?.append(Data("\n".utf8))
        try LoomPluginArchive.make(files).write(to: archiveURL)
        XCTAssertThrowsError(try install(XCTUnwrap(listed.first), from: official))
        XCTAssertThrowsError(try LoomPluginPublisher(repository: root, key: key, compile: compile).publish())
        try firstArchive.write(to: archiveURL)

        var envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: firstIndex) as? [String: Any])
        let payload = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(envelope["payload"] as? String)))
        envelope["payload"] = Data(String(decoding: payload, as: UTF8.self).replacingOccurrences(of: "Network Review Demo", with: "Network Review Demo!").utf8).base64EncodedString()
        try JSONSerialization.data(withJSONObject: envelope).write(to: root.appendingPathComponent("index.json"))
        XCTAssertThrowsError(try entries(official))
        try firstIndex.write(to: root.appendingPathComponent("index.json"))

        let unchanged = try LoomPluginPublisher(repository: root, key: key, compile: compile).publish()
        XCTAssertEqual(unchanged.unchanged, ["\(pluginID) 1.0.0"])
        XCTAssertEqual(unchanged.published, [])
        XCTAssertFalse(unchanged.indexWritten)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("index.json")), firstIndex)

        let source = root.appendingPathComponent("sources/\(pluginID)/documents/main.loom")
        try (String(contentsOf: source, encoding: .utf8) + "\n").write(to: source, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try LoomPluginPublisher(repository: root, key: key, compile: compile).publish()) {
            XCTAssertTrue($0.localizedDescription.contains("raise \"version\""), $0.localizedDescription)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("packages/\(pluginID)/1.0.1.loomplugin").path))

        try setVersion("1.0.1", in: root)
        let bumped = try LoomPluginPublisher(repository: root, key: key, compile: compile).publish()
        XCTAssertEqual(bumped.published, ["\(pluginID) 1.0.1"])
        XCTAssertEqual(try Data(contentsOf: archiveURL), firstArchive)
        let latest = try entries(official)
        XCTAssertEqual(latest.map(\.version.description), ["1.0.1"])
        XCTAssertNoThrow(try install(XCTUnwrap(latest.first), from: official))

        try setVersion("1.0.0", in: root)
        XCTAssertThrowsError(try LoomPluginPublisher(repository: root, key: key, compile: compile).publish())
    }

    func testPlaceholdersAreFilledFromTheSecretsFile() throws {
        let root = try repositoryWithFixture()
        let manifest = root.appendingPathComponent("sources/\(pluginID)/plugin.json")
        let text = try String(contentsOf: manifest, encoding: .utf8)
        try text.replacingOccurrences(of: "\"Check a service status endpoint.\"", with: "\"Check ${STATUS_TOKEN} status.\"")
            .write(to: manifest, atomically: true, encoding: .utf8)
        let key = Curve25519.Signing.PrivateKey()
        XCTAssertThrowsError(try LoomPluginPublisher(repository: root, key: key, compile: compile).publish()) {
            XCTAssertTrue($0.localizedDescription.contains("${STATUS_TOKEN}"), $0.localizedDescription)
        }
        let env = root.appendingPathComponent("plugins.env")
        try "# runner secrets\nexport STATUS_TOKEN=\"abc-123\"\n".write(to: env, atomically: true, encoding: .utf8)
        let secrets = try LoomPluginPublisher.secrets(at: env)
        XCTAssertEqual(secrets, ["STATUS_TOKEN": "abc-123"])
        let report = try LoomPluginPublisher(repository: root, key: key, secrets: secrets, compile: compile).publish()
        XCTAssertEqual(report.substitutions, ["sources/\(pluginID)/plugin.json: ${STATUS_TOKEN}"])
        let archive = try Data(contentsOf: root.appendingPathComponent("packages/\(pluginID)/1.0.0.loomplugin"))
        let published = try XCTUnwrap(LoomPluginArchive.files(archive)["plugin.json"])
        XCTAssertTrue(String(decoding: published, as: UTF8.self).contains("Check abc-123 status."))
        XCTAssertTrue(try String(contentsOf: manifest, encoding: .utf8).contains("${STATUS_TOKEN}"))

        try "TOKEN=\"a\\\"b\"\n".write(to: env, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try LoomPluginPublisher.secrets(at: env))
    }

    func testModelsAndSoundsPublishThroughTheServiceImportersAndInstall() throws {
        let root = try temporaryDirectory()
        let id = "org.example.assets"
        let source = root.appendingPathComponent("sources/\(id)")
        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/PublishAssets")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("documents"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: assets, to: source.appendingPathComponent("assets"))
        let glb = try Data(contentsOf: assets.appendingPathComponent("koi.glb"))
        let m4a = try Data(contentsOf: assets.appendingPathComponent("tick.m4a"))
        func writeManifest(modelHash: String) throws {
            try Data("""
                {
                  "format": 1, "id": "\(id)", "name": "Asset Demo", "version": "1.0.0", "author": "Fixture Publisher",
                  "minimumEngineVersion": "1.8.0",
                  "documents": {"main": "documents/main.loom"},
                  "permissions": [
                    {"id": "assets.3d", "required": true, "reason": "Show the bundled koi model."},
                    {"id": "audio", "required": false, "reason": "Play the bundled tick sound."}
                  ],
                  "extensions": [{"id": "settings", "point": "settings", "document": "main", "title": "Asset Demo"}],
                  "assetHashes": {"assets/koi.glb": "\(modelHash)", "assets/tick.m4a": "\(LoomPluginPackage.sha256Hex(m4a))"}
                }
                """.utf8).write(to: source.appendingPathComponent("plugin.json"))
        }
        try Data("VStack {\n    Text(\"Assets\")\n}\n".utf8).write(to: source.appendingPathComponent("documents/main.loom"))
        let key = Curve25519.Signing.PrivateKey()

        try writeManifest(modelHash: String(repeating: "0", count: 64))
        XCTAssertThrowsError(try LoomPluginPublisher(repository: root, key: key, compile: compile).publish()) {
            XCTAssertTrue($0.localizedDescription.contains("assets/koi.glb"), $0.localizedDescription)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("index.json").path))

        try writeManifest(modelHash: LoomPluginPackage.sha256Hex(glb))
        let report = try LoomPluginPublisher(repository: root, key: key, compile: compile).publish()
        XCTAssertEqual(report.published, ["\(id) 1.0.0"])

        let official = repository(root, key: key.publicKey)
        let entry = try XCTUnwrap(entries(official).first)
        var download: Result<Data, Error>?
        _ = official.archive(entry) { download = $0 }
        let package = try official.package(XCTUnwrap(download).get(), entry: entry, compile: compile,
                                           importModel: LoomPluginPublisher.importModel, decodeAudio: LoomPluginPublisher.decodeAudio)
        XCTAssertEqual(package.manifest.minimumEngineVersion.description, "1.8.0")
        XCTAssertNotNil(package.importedModels["koi.glb"])
        XCTAssertNotNil(package.importedSounds["tick.m4a"])
        XCTAssertEqual(package.importedModels["koi.glb"], try LoomPluginPublisher.importModel(glb, "glb", ""))

        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey.rawRepresentation)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root.appendingPathComponent("installed"), store: { store },
                                              verifier: trust.verifier, requireTrustedInstall: true, compile: compile)
        let plan = try registry.prepare(package, replaceGrants: true)
        try registry.install(plan, consent: LoomPluginReviewConsent(offered: plan.added, required: package.manifest.requiredGrants).grants)
        XCTAssertEqual(registry.record(id)?.digest, entry.digest)

        XCTAssertThrowsError(try LoomPluginPublisher.importModel(glb, "usdz", ""))
        XCTAssertThrowsError(try LoomPluginPublisher.decodeAudio(glb, "m4a", ""))
    }

    func testKeygenWritesAPrivateKeyOnlyTheOwnerReads() throws {
        let folder = try temporaryDirectory().appendingPathComponent("keys")
        let publicText = try LoomPluginPublisher.keygen(folder)
        let privateURL = folder.appendingPathComponent(LoomPluginPublisher.privateKeyFile)
        let key = try LoomPluginPublisher.privateKey(at: privateURL)
        XCTAssertEqual(key.publicKey.rawRepresentation.base64EncodedString(), publicText)
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: privateURL.path)[.posixPermissions] as? Int)
        XCTAssertEqual(mode & 0o777, 0o600)
        XCTAssertThrowsError(try LoomPluginPublisher.keygen(folder))
    }
}
