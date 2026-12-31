#if canImport(AppKit)
import AppKit
#endif
import Foundation
import ContentDigest
import LoomCompiler
import LoomCompilerXPC
@_spi(LoomTools) import LoomUI
import PlatformServices
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins
@_spi(LoomPluginTools) @testable import LoomPluginsCore

@available(macOS 10.15, *)
final class PluginCatalogUpdateTests: PluginUpdateTestCase {
    private let base = "https://plugins.example.com/"

    private var indexURL: String { base + "index.json" }

    private func packageURL(_ version: String) -> String { base + "packages/\(id)/\(version).loomplugin" }

    private func files(version: String, grants: [String] = ["store"], engine: String = "1.0.0", updates: [String: String]? = nil) throws -> [String: Data] {
        try updateFiles(version: version, grants: grants, engine: engine, updates: updates)
    }

    private func catalogEntry(_ version: String, _ files: [String: Data]) throws -> LoomPluginRepository.Entry {
        LoomPluginRepository.Entry(id: id, name: "Updates", author: "Example", version: try LoomPluginVersion(version),
                                   digest: LoomPluginPackage.hash(files))
    }

    private func signedIndex(_ entries: [LoomPluginRepository.Entry], key: Ed25519.SigningKey) throws -> Data {
        try LoomPluginRepository.signedIndex(entries) { input in
            LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID, signature: key.signature(for: input))
        }
    }

    private func installed(grants: [String] = ["store"], updates: [String: String]? = nil,
                           key: Ed25519.SigningKey = Ed25519.SigningKey()) throws -> Setup {
        try installedUpdate({ try files(version: "1.0.0", grants: grants, updates: updates) }, grants: grants, key: key)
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

    private func publish(_ version: String, grants: [String] = ["store"], engine: String = "1.0.0", key: Ed25519.SigningKey,
                         indexKey: Ed25519.SigningKey? = nil, on network: FakeNetwork) throws {
        let contents = try files(version: version, grants: grants, engine: engine)
        network.responses[indexURL] = try signedIndex([catalogEntry(version, contents)], key: indexKey ?? key)
        network.responses[packageURL(version)] = try archive(contents, key: key)
    }

    func testCatalogUpdateReviewNewerEngineAndManualCheck() throws {
        let setup = try installed()
        let network = FakeNetwork()
        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))
        let record = try XCTUnwrap(setup.registry.record(id))
        XCTAssertTrue(updates.isUpdatable(record))
        XCTAssertTrue(updates.updatesFromCatalog(record))
        XCTAssertEqual(updates.sourceName(record), "plugins.example.com")

        try publish("1.0.1", key: setup.key, on: network)
        XCTAssertEqual(check(updates), [id: .updated(try LoomPluginVersion("1.0.1"))])
        XCTAssertEqual(network.requested, [indexURL, packageURL("1.0.1")])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.1")
        XCTAssertNil(setup.registry.record(id)?.availableUpdate)

        network.requested = []
        XCTAssertEqual(check(updates), [id: .upToDate])
        XCTAssertEqual(network.requested, [indexURL])

        try publish("1.1.0", grants: ["store", "notifications"], key: setup.key, on: network)
        XCTAssertEqual(check(updates), [id: .needsReview(try LoomPluginVersion("1.1.0"))])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.1")
        let review = expectation(description: "review")
        updates.reviewPackage(id) { result in
            XCTAssertEqual((try? result.get())?.manifest.version.description, "1.1.0")
            review.fulfill()
        }
        wait(for: [review], timeout: 20)

        try publish("2.0.0", engine: "99.0.0", key: setup.key, on: network)
        let v2 = try LoomPluginVersion("2.0.0")
        let e99 = try LoomPluginVersion("99.0.0")
        XCTAssertEqual(check(updates), [id: .needsNewerApp(version: v2, engine: e99)])
        XCTAssertEqual(setup.registry.record(id)?.availableUpdate, LoomPluginAvailableUpdate(version: v2, minimumEngineVersion: e99))

        try setup.registry.setAutoUpdate(false, plugin: id)
        try publish("1.0.2", key: setup.key, on: network)
        network.requested = []
        XCTAssertEqual(check(updates), [:])
        XCTAssertTrue(network.requested.isEmpty)
        XCTAssertEqual(check(updates, only: id, manual: true), [id: .updated(try LoomPluginVersion("1.0.2"))])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.2")
    }

    func testCatalogIgnoresOtherSignersAndLowerVersions() throws {
        let setup = try installed()
        let network = FakeNetwork()
        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))

        try publish("0.9.0", key: setup.key, on: network)
        XCTAssertEqual(check(updates), [id: .upToDate])
        XCTAssertEqual(network.requested, [indexURL])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.0")

        try publish("1.0.1", key: Ed25519.SigningKey(), indexKey: setup.key, on: network)
        guard case .failed? = check(updates)[id] else { return XCTFail("a catalog package signed by another key must not install") }
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.0")

        try publish("1.0.1", key: setup.key, indexKey: Ed25519.SigningKey(), on: network)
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

    func testWithoutCatalogAndGitHubFeedPrecedence() throws {
        let setup = try installed()
        let network = FakeNetwork()
        let none = updater(setup, network: network, catalog: nil)
        let record = try XCTUnwrap(setup.registry.record(id))
        XCTAssertFalse(none.isUpdatable(record))
        XCTAssertEqual(check(none, manual: true), [:])
        XCTAssertEqual(check(none, only: id, manual: true), [id: .unavailable])

        let updates = updater(setup, network: network, catalog: try catalog(setup.trust, network: network))
        guard case .failed? = check(updates)[id] else { return XCTFail() }
        network.responses[indexURL] = try signedIndex([], key: setup.key)
        XCTAssertEqual(check(updates), [id: .upToDate])

        let ghSetup = try installed(updates: ["repository": "https://github.com/example/plugins"])
        let ghNetwork = FakeNetwork()
        let ghUpdates = updater(ghSetup, network: ghNetwork, catalog: try catalog(ghSetup.trust, network: ghNetwork))
        let ghRecord = try XCTUnwrap(ghSetup.registry.record(id))
        XCTAssertTrue(ghUpdates.isUpdatable(ghRecord) && !ghUpdates.updatesFromCatalog(ghRecord))
        XCTAssertEqual(ghUpdates.sourceName(ghRecord), "github.com/example/plugins")
        let next = try archive(files(version: "1.0.1", updates: ["repository": "https://github.com/example/plugins"]), key: ghSetup.key)
        let asset = "https://github.com/example/plugins/releases/download/v1.0.1/updates-1.0.1.loomplugin"
        ghNetwork.responses[feed] = try JSONSerialization.data(withJSONObject: ["format": 1, "plugins": [[
            "id": id, "version": "1.0.1", "minimumEngineVersion": "1.0.0", "url": asset, "sha256": LoomPluginPackage.sha256Hex(next), "size": next.count
        ]]], options: [.sortedKeys])
        ghNetwork.responses[asset] = next
        try publish("2.0.0", key: ghSetup.key, on: ghNetwork)
        XCTAssertEqual(check(ghUpdates), [id: .updated(try LoomPluginVersion("1.0.1"))])
        XCTAssertEqual(ghNetwork.requested, [feed, asset])
    }

    private func makeInterface() throws -> (Setup, FakeNetwork, LoomPluginRepository, LoomPluginInterface) {
        startPluginTestApplication()
        let setup = try installed()
        let network = FakeNetwork()
        let window = pluginTestWindow(CGRect(x: 0, y: 0, width: 420, height: 560))
        addTeardownBlock { window.close() }
        let repository = try repository(setup.trust, network: network)
        let interface = LoomPluginInterface(runtime: setup.runtime, parent: window, placementFile: try pluginTestDirectory().appendingPathComponent("panels.json"),
                                            theme: { .light }, compile: compile, trust: setup.trust, repository: repository,
                                            localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        return (setup, network, repository, interface)
    }

    func testClosingAProgressSheetIgnoresThePendingArchiveReply() throws {
        let (_, network, repository, interface) = try makeInterface()
        var cancelProgress: (() -> Void)?
        var messages: [String] = []
        interface.showToast = { messages.append($0) }
        interface.presentModal = { request, event, closed in
            cancelProgress = { event("cancel", []) }
            return LoomPluginModalPresentation(view: LoomPluginInterface.view(request.id, theme: .light, state: request.state), close: closed)
        }
        let entry = try catalogEntry("2.0.0", files(version: "2.0.0"))
        for close in [interface.closeSettings, interface.dismiss, { cancelProgress?() }] as [() -> Void] {
            interface.download(entry, from: repository)
            XCTAssertEqual(interface.settingsState()["busy"], .bool(true))
            close()
            XCTAssertEqual(interface.settingsState()["busy"], .bool(false))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.21))
        }
        XCTAssertEqual(network.requested, Array(repeating: packageURL("2.0.0"), count: 3))
        XCTAssertTrue(messages.isEmpty)
    }

    func testAChosenFileIsReviewedBeforeTheAddPluginWindowHasClosed() throws {
        let (setup, _, _, interface) = try makeInterface()
        let file = try pluginTestDirectory().appendingPathComponent("next.loomplugin"), panels = HeadlessFilePanels(), usual = Platform.current
        let shown = expectation(description: "install")
        try archive(files(version: "2.0.0"), key: setup.key).write(to: file)
        panels.chosen = [file]
        Platform.install(Platform.headless(filePanels: panels))
        defer { Platform.install(usual) }
        interface.presentModal = { request, event, _ in
            if request.id == "plugin.install" { shown.fulfill() }
            if request.id == "plugin.url" { DispatchQueue.main.async { event("file", []) } }
            return LoomPluginModalPresentation(view: LoomPluginInterface.view(request.id, theme: .light, state: request.state), close: {})
        }
        interface.handleSettingsAction("add", args: [])
        wait(for: [shown], timeout: 20)
    }
}
