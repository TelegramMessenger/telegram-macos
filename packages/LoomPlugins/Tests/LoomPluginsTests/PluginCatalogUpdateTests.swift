import AppKit
import CryptoKit
import LoomAssetServer
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
@_spi(LoomTools) import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

@available(macOS 10.15, *)
final class PluginCatalogUpdateTests: XCTestCase {
    private let id = "org.example.updates"
    private let base = "https://plugins.example.com/"
    private let feed = "https://raw.githubusercontent.com/example/plugins/HEAD/index.json"

    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

    private let compile: LoomPluginPackage.Compile = { source, id, modules in
        try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id)
    }

    private var indexURL: String { base + "index.json" }

    private func packageURL(_ version: String) -> String { base + "packages/\(id)/\(version).loomplugin" }

    private func temporaryDirectory() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return path
    }

    private func files(version: String, grants: [String] = ["store"], engine: String = "1.0.0", updates: [String: String]? = nil) throws -> [String: Data] {
        var manifest: [String: Any] = [
            "format": 1, "id": id, "name": "Updates", "author": "Example", "version": version, "minimumEngineVersion": engine,
            "documents": ["main": "documents/main.loom"],
            "extensions": [["id": "main", "point": "settings", "document": "main", "title": "Updates"]],
            "permissions": grants.map { ["id": $0, "required": false, "reason": "Fixture permission"] }
        ]
        if let updates { manifest["updates"] = updates }
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]),
                "documents/main.loom": Data("Text(\"Updates \(version)\")".utf8)]
    }

    private func archive(_ files: [String: Data], key: Curve25519.Signing.PrivateKey) throws -> Data {
        var contents = files
        let digest = try XCTUnwrap(LoomPluginArchive.digestBytes(LoomPluginPackage.hash(files)))
        contents["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID,
                                                                                   signature: key.signature(for: digest)))
        return try LoomPluginArchive.make(contents)
    }

    private func catalogEntry(_ version: String, _ files: [String: Data]) throws -> LoomPluginRepository.Entry {
        LoomPluginRepository.Entry(id: id, name: "Updates", author: "Example", version: try LoomPluginVersion(version),
                                   digest: LoomPluginPackage.hash(files))
    }

    private func signedIndex(_ entries: [LoomPluginRepository.Entry], key: Curve25519.Signing.PrivateKey) throws -> Data {
        try LoomPluginRepository.signedIndex(entries) { input in
            LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID, signature: try key.signature(for: input))
        }
    }

    private final class FakeNetwork {
        var responses: [String: Data] = [:]
        var requested: [String] = []

        func fetch(_ url: URL, _ limit: Int, _ timeout: TimeInterval, _ complete: @escaping (Result<Data, Error>) -> Void) -> () -> Void {
            requested.append(url.absoluteString)
            let result: Result<Data, Error> = responses[url.absoluteString].map { $0.count <= limit ? .success($0) : .failure(LoomPluginError.budget("limit")) }
                ?? .failure(LoomPluginError.unavailable("404"))
            DispatchQueue.main.async { complete(result) }
            return {}
        }
    }

    private struct Setup {
        let registry: LoomPluginRegistry
        let runtime: LoomPluginRuntime
        let key: Curve25519.Signing.PrivateKey
        let trust: LoomPluginInstallTrust
    }

    private func installed(grants: [String] = ["store"], updates: [String: String]? = nil,
                           key: Curve25519.Signing.PrivateKey = Curve25519.Signing.PrivateKey()) throws -> Setup {
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey.rawRepresentation)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: temporaryDirectory(), store: { store }, verifier: trust.verifier,
                                              requireTrustedInstall: true, compile: compile)
        let package = try LoomPluginPackage(archive: archive(files(version: "1.0.0", grants: grants, updates: updates), key: key),
                                            verifier: trust.verifier, compile: compile)
        try registry.install(registry.prepare(package, replaceGrants: true), consent: Set(grants))
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        return Setup(registry: registry, runtime: runtime, key: key, trust: trust)
    }

    private func repository(_ trust: LoomPluginInstallTrust, network: FakeNetwork) throws -> LoomPluginRepository {
        LoomPluginRepository(base: try XCTUnwrap(URL(string: base)), verify: try XCTUnwrap(trust.official), signer: trust.publisherSigner) { url, limit, complete in
            network.fetch(url, limit, 0, complete)
        }
    }

    private func catalog(_ trust: LoomPluginInstallTrust, network: FakeNetwork) throws -> LoomPluginUpdateCatalog {
        try XCTUnwrap(LoomPluginUpdateCatalog(repository: repository(trust, network: network), compile: compile, importModel: nil))
    }

    private func updater(_ setup: Setup, network: FakeNetwork, catalog: LoomPluginUpdateCatalog?) -> LoomPluginUpdater {
        LoomPluginUpdater(runtime: setup.runtime, verifier: setup.trust.verifier, compile: compile, importModel: nil, catalog: catalog,
                          fetch: network.fetch, after: { _, _ in {} }, feedOverride: nil)
    }

    private func check(_ updater: LoomPluginUpdater, only: String? = nil, manual: Bool = false) -> [String: LoomPluginUpdater.Outcome] {
        let done = expectation(description: "check")
        var outcomes: [String: LoomPluginUpdater.Outcome] = [:]
        updater.check(only, manual: manual) {
            outcomes = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return outcomes
    }

    private func publish(_ version: String, grants: [String] = ["store"], engine: String = "1.0.0", key: Curve25519.Signing.PrivateKey,
                         indexKey: Curve25519.Signing.PrivateKey? = nil, on network: FakeNetwork) throws {
        let contents = try files(version: version, grants: grants, engine: engine)
        network.responses[indexURL] = try signedIndex([catalogEntry(version, contents)], key: indexKey ?? key)
        network.responses[packageURL(version)] = try archive(contents, key: key)
    }

    func testCatalogPluginUpdatesSilentlyWhenPermissionsAreUnchanged() throws {
        let setup = try installed()
        let network = FakeNetwork()
        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))
        let record = try XCTUnwrap(setup.registry.record(id))
        XCTAssertNil(record.manifest.updates)
        XCTAssertTrue(updates.isUpdatable(record))
        XCTAssertTrue(updates.updatesFromCatalog(record))
        XCTAssertEqual(updates.sourceName(record), "plugins.example.com")

        try publish("1.0.1", key: setup.key, on: network)
        XCTAssertEqual(check(updates), [id: .updated(try LoomPluginVersion("1.0.1"))])
        XCTAssertEqual(network.requested, [indexURL, packageURL("1.0.1")])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.1")
        XCTAssertEqual(setup.registry.record(id)?.grants, ["store"])
        XCTAssertNil(setup.registry.record(id)?.availableUpdate)

        network.requested = []
        XCTAssertEqual(check(updates), [id: .upToDate])
        XCTAssertEqual(network.requested, [indexURL])
    }

    func testCatalogUpdateWithANewPermissionWaitsForReview() throws {
        let setup = try installed()
        let network = FakeNetwork()
        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))

        try publish("1.1.0", grants: ["store", "notifications"], key: setup.key, on: network)
        XCTAssertEqual(check(updates), [id: .needsReview(try LoomPluginVersion("1.1.0"))])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.0")
        XCTAssertEqual(setup.registry.record(id)?.availableUpdate, LoomPluginAvailableUpdate(version: try LoomPluginVersion("1.1.0")))

        network.requested = []
        XCTAssertEqual(check(updates), [id: .needsReview(try LoomPluginVersion("1.1.0"))])
        XCTAssertEqual(network.requested, [indexURL])

        let review = expectation(description: "review")
        updates.reviewPackage(id) { result in
            let package = try? result.get()
            XCTAssertEqual(package?.manifest.version.description, "1.1.0")
            XCTAssertEqual(package?.signer, setup.trust.publisherSigner)
            review.fulfill()
        }
        wait(for: [review], timeout: 20)
        XCTAssertEqual(network.requested, [indexURL, indexURL, packageURL("1.1.0")])
    }

    func testCatalogUpdateForANewerEngineWaitsForTelegram() throws {
        let setup = try installed()
        let network = FakeNetwork()
        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))

        try publish("2.0.0", engine: "99.0.0", key: setup.key, on: network)
        let version = try LoomPluginVersion("2.0.0")
        let engine = try LoomPluginVersion("99.0.0")
        XCTAssertEqual(check(updates), [id: .needsNewerApp(version: version, engine: engine)])
        XCTAssertEqual(setup.registry.record(id)?.availableUpdate, LoomPluginAvailableUpdate(version: version, minimumEngineVersion: engine))
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.0")

        network.requested = []
        XCTAssertEqual(check(updates), [id: .needsNewerApp(version: version, engine: engine)])
        XCTAssertEqual(network.requested, [indexURL])
    }

    func testCatalogIgnoresOtherSignersAndLowerVersions() throws {
        let setup = try installed()
        let network = FakeNetwork()
        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))

        try publish("0.9.0", key: setup.key, on: network)
        XCTAssertEqual(check(updates), [id: .upToDate])
        XCTAssertEqual(network.requested, [indexURL])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.0")

        try publish("1.0.1", key: Curve25519.Signing.PrivateKey(), indexKey: setup.key, on: network)
        guard case .failed? = check(updates)[id] else { return XCTFail("a catalog package signed by another key must not install") }
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.0")

        try publish("1.0.1", key: setup.key, indexKey: Curve25519.Signing.PrivateKey(), on: network)
        guard case .failed? = check(updates)[id] else { return XCTFail("an index signed by another key must be refused") }
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.0")

        try publish("1.0.1", key: setup.key, on: network)
        let switching = try catalog(setup.trust, network: network)
        let impostor = LoomPluginUpdateCatalog(signer: switching.signer, name: switching.name, index: switching.index, archive: switching.archive) { [compile] bytes, _ in
            try LoomPluginPackage(archive: bytes, verifier: { _, _ in "another-publisher" }, compile: compile)
        }
        guard case .failed? = check(updater(setup, network: network, catalog: impostor))[id] else {
            return XCTFail("a package from another publisher must not replace the installed one")
        }
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.0")

        let other = try installed()
        let foreignCatalog = try catalog(setup.trust, network: network)
        let foreign = updater(other, network: network, catalog: foreignCatalog)
        let record = try XCTUnwrap(other.registry.record(id))
        XCTAssertFalse(foreign.isUpdatable(record))
        XCTAssertEqual(foreign.sourceName(record), "")
        network.requested = []
        XCTAssertEqual(check(foreign, manual: true), [:])
        XCTAssertTrue(network.requested.isEmpty)
        XCTAssertEqual(other.registry.record(id)?.manifest.version.description, "1.0.0")
    }

    func testWithoutACatalogNothingChanges() throws {
        let setup = try installed()
        let network = FakeNetwork()
        let none = updater(setup, network: network, catalog: nil)
        let record = try XCTUnwrap(setup.registry.record(id))
        XCTAssertFalse(none.isUpdatable(record))
        XCTAssertEqual(check(none, manual: true), [:])
        XCTAssertEqual(check(none, only: id, manual: true), [id: .unavailable])
        XCTAssertTrue(network.requested.isEmpty)

        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))
        guard case .failed? = check(updates)[id] else { return XCTFail("an unreachable catalog reports a failed check") }
        XCTAssertEqual(network.requested, [indexURL])

        network.responses[indexURL] = try signedIndex([], key: setup.key)
        XCTAssertEqual(check(updates), [id: .upToDate])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.0")
        XCTAssertNil(setup.registry.record(id)?.availableUpdate)
    }

    func testGitHubFeedPluginsKeepTheirFeedWhenACatalogIsPresent() throws {
        let setup = try installed(updates: ["repository": "https://github.com/example/plugins"])
        let network = FakeNetwork()
        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))
        let record = try XCTUnwrap(setup.registry.record(id))
        XCTAssertTrue(updates.isUpdatable(record))
        XCTAssertFalse(updates.updatesFromCatalog(record))
        XCTAssertEqual(updates.sourceName(record), "github.com/example/plugins")

        let next = try archive(files(version: "1.0.1", updates: ["repository": "https://github.com/example/plugins"]), key: setup.key)
        let asset = "https://github.com/example/plugins/releases/download/v1.0.1/updates-1.0.1.loomplugin"
        network.responses[feed] = try JSONSerialization.data(withJSONObject: ["format": 1, "plugins": [[
            "id": id, "version": "1.0.1", "minimumEngineVersion": "1.0.0", "url": asset,
            "sha256": LoomPluginPackage.sha256Hex(next), "size": next.count
        ]]], options: [.sortedKeys])
        network.responses[asset] = next
        try publish("2.0.0", key: setup.key, on: network)
        XCTAssertEqual(check(updates), [id: .updated(try LoomPluginVersion("1.0.1"))])
        XCTAssertEqual(network.requested, [feed, asset])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.1")
    }

    func testManualCheckIncludesTheCatalog() throws {
        let setup = try installed()
        let network = FakeNetwork()
        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))
        try setup.registry.setAutoUpdate(false, plugin: id)
        try publish("1.0.1", key: setup.key, on: network)

        XCTAssertEqual(check(updates), [:])
        XCTAssertTrue(network.requested.isEmpty)

        XCTAssertEqual(check(updates, only: id, manual: true), [id: .updated(try LoomPluginVersion("1.0.1"))])
        XCTAssertEqual(network.requested, [indexURL, packageURL("1.0.1")])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.1")
    }

    func testDetailsNameTheCatalogAndTheBadgeShowsAWaitingUpdate() throws {
        _ = NSApplication.shared
        let setup = try installed()
        let network = FakeNetwork()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 560), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let interface = LoomPluginInterface(runtime: setup.runtime, parent: window, placementFile: try temporaryDirectory().appendingPathComponent("panels.json"),
                                            theme: { .light }, compile: compile, trust: setup.trust,
                                            repository: try repository(setup.trust, network: network), localize: { $0 },
                                            dock: { _, _ in false })
        defer { interface.dismiss() }
        try setup.registry.setAvailableUpdate(LoomPluginAvailableUpdate(version: try LoomPluginVersion("1.1.0")), plugin: id,
                                              digest: try XCTUnwrap(setup.registry.record(id)).digest)
        interface.handleSettingsAction("details", args: [.string(id)])
        let state = interface.settingsState()
        XCTAssertEqual(state["updatable"], .bool(true))
        guard case let .record(selected)? = state["selected"] else { return XCTFail("no selected plugin") }
        XCTAssertEqual(selected["updatesCatalog"], .bool(true))
        XCTAssertEqual(selected["updates"], .string("plugins.example.com"))
        let details = LoomPluginInterface.view("plugin.details", theme: .light, state: state, size: NSSize(width: 420, height: 1600))
        details.updateNow()
        XCTAssertNotNil(details.element(id: "reviewUpdate:\(id)"))
        XCTAssertNotNil(details.element(id: "checkUpdates:\(id)"))

        let chrome = LoomPluginFloatingChrome(name: "Updates", icon: "", theme: .light, leading: [], trailing: [], localize: { $0 }, images: nil)
        chrome.layout(width: 800, leadingObstruction: 0)
        XCTAssertNil(chrome.badge.element(id: "badge-update"))
        chrome.setUpdate(.string("1.1.0"))
        XCTAssertNotNil(chrome.badge.element(id: "badge-update"))
        chrome.setUpdate(.string(""))
        XCTAssertNil(chrome.badge.element(id: "badge-update"))

        let page = LoomPluginInterface.view("plugin.pageBadge", theme: .light, state: ["name": .string("Updates"), "update": .string("1.1.0")],
                                            size: LoomPluginPage.badgeSize)
        page.updateNow()
        XCTAssertNotNil(page.element(id: "badge-update"))
    }
}
