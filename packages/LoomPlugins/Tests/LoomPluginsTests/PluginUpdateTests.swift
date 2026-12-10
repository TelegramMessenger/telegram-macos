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
final class PluginUpdateTests: XCTestCase {
    private let id = "org.example.updates"
    private let repository = "https://github.com/example/plugins"

    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

    private let compile: LoomPluginPackage.Compile = { source, id, modules in
        try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id)
    }

    private func temporaryDirectory() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return path
    }

    private func files(version: String, grants: [String] = ["store"], engine: String = "1.0.0", bot: [String: String]? = nil,
                       updates: [String: String]? = ["repository": "https://github.com/example/plugins"]) throws -> [String: Data] {
        var manifest: [String: Any] = [
            "format": 1, "id": id, "name": "Updates", "author": "Example", "version": version, "minimumEngineVersion": engine,
            "documents": ["main": "documents/main.loom"],
            "extensions": [["id": "main", "point": "settings", "document": "main", "title": "Updates"]],
            "permissions": grants.map { ["id": $0, "required": false, "reason": "Fixture permission"] }
        ]
        if let updates { manifest["updates"] = updates }
        if let bot { manifest["bot"] = bot }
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

    private func entry(_ version: String, _ bytes: Data, engine: String = "1.0.0", url: String? = nil) -> [String: Any] {
        ["id": id, "version": version, "minimumEngineVersion": engine,
         "url": url ?? "\(repository)/releases/download/v\(version)/updates-\(version).loomplugin",
         "sha256": LoomPluginPackage.sha256Hex(bytes), "size": bytes.count]
    }

    private func index(_ entries: [[String: Any]], format: Int = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["format": format, "plugins": entries], options: [.sortedKeys])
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

    private func installed(version: String = "1.0.0", grants: [String] = ["store"], bot: [String: String]? = nil) throws -> Setup {
        let key = Curve25519.Signing.PrivateKey()
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey.rawRepresentation)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: temporaryDirectory(), store: { store }, verifier: trust.verifier,
                                              requireTrustedInstall: true, compile: compile)
        let package = try LoomPluginPackage(archive: archive(files(version: version, grants: grants, bot: bot), key: key),
                                            verifier: trust.verifier, compile: compile)
        try registry.install(registry.prepare(package, replaceGrants: true), consent: Set(grants))
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        return Setup(registry: registry, runtime: runtime, key: key, trust: trust)
    }

    private func updater(_ setup: Setup, network: FakeNetwork, override: URL? = nil,
                         after: @escaping LoomPluginUpdater.After = { _, _ in {} }, now: @escaping () -> Date = Date.init) -> LoomPluginUpdater {
        LoomPluginUpdater(runtime: setup.runtime, verifier: setup.trust.verifier, compile: compile, importModel: nil,
                          fetch: network.fetch, after: after, now: now, feedOverride: override)
    }

    private func check(_ updater: LoomPluginUpdater, manual: Bool = false) -> [String: LoomPluginUpdater.Outcome] {
        let done = expectation(description: "check")
        var outcomes: [String: LoomPluginUpdater.Outcome] = [:]
        updater.check(nil, manual: manual) {
            outcomes = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return outcomes
    }

    private let feed = "https://raw.githubusercontent.com/example/plugins/HEAD/index.json"

    func testSourceAcceptsOnlyGitHubRepositoriesAndReleaseAssets() throws {
        let source = LoomPluginUpdateSource(repository: repository)
        XCTAssertTrue(source.isValid)
        XCTAssertEqual(source.feedURL?.absoluteString, feed)
        XCTAssertEqual(LoomPluginUpdateSource(repository: repository, path: "plugins/terminal").feedURL?.absoluteString,
                       "https://raw.githubusercontent.com/example/plugins/HEAD/plugins/terminal/index.json")
        XCTAssertEqual(LoomPluginUpdateSource(repository: repository, path: "plugins/terminal").displayName, "github.com/example/plugins/plugins/terminal")
        for invalid in ["http://github.com/example/plugins", "https://gitlab.com/example/plugins", "https://github.com/example",
                        "https://github.com/example/plugins/", "https://github.com/example/plugins.git", "https://github.com/-example/plugins",
                        "https://github.com/example/plugins?x=1", "https://github.com/example/../plugins", "https://user@github.com/example/plugins",
                        "https://github.com:8443/example/plugins", "https://github.com/exa mple/plugins"] {
            XCTAssertFalse(LoomPluginUpdateSource(repository: invalid).isValid, invalid)
        }
        for path in ["../x", "a//b", "/a", "a/", "a/./b", "a b", String(repeating: "a/", count: 8) + "a"] {
            XCTAssertFalse(LoomPluginUpdateSource(repository: repository, path: path).isValid, path)
        }
        XCTAssertNotNil(source.releaseAsset("https://github.com/example/plugins/releases/download/v1.0.1/x-1.0.1.loomplugin"))
        XCTAssertNotNil(source.releaseAsset("https://github.com/Example/Plugins/releases/download/v1/x.loomplugin"))
        for invalid in ["https://github.com/other/plugins/releases/download/v1/x.loomplugin",
                        "https://github.com/example/plugins/releases/download/v1/x.zip",
                        "https://github.com/example/plugins/releases/download/v1/x.loomplugin?token=1",
                        "https://github.com/example/plugins/releases/download/../x.loomplugin",
                        "https://github.com/example/plugins/raw/main/x.loomplugin",
                        "http://github.com/example/plugins/releases/download/v1/x.loomplugin",
                        "https://evil.example/example/plugins/releases/download/v1/x.loomplugin",
                        "file:///tmp/x.loomplugin"] {
            XCTAssertNil(source.releaseAsset(invalid), invalid)
        }
        for allowed in ["https://github.com/a", "https://raw.githubusercontent.com/a", "https://objects.githubusercontent.com/a?sig=1",
                        "https://release-assets.githubusercontent.com/a?sig=1"] {
            XCTAssertTrue(LoomPluginUpdateSource.allowedHost(try XCTUnwrap(URL(string: allowed))), allowed)
        }
        for refused in ["http://github.com/a", "https://github.com.evil.example/a", "https://evil.example/github.com", "https://u:p@github.com/a",
                        "https://github.com:8443/a", "https://gist.githubusercontent.com/a", "file:///etc/hosts"] {
            XCTAssertFalse(LoomPluginUpdateSource.allowedHost(try XCTUnwrap(URL(string: refused))), refused)
        }
    }

    func testManifestUpdatesFieldIsValidatedAndDoesNotChangeInstalledIdentity() throws {
        let package = try LoomPluginPackage(files: files(version: "1.0.0"), compile: compile)
        XCTAssertEqual(package.manifest.updates, LoomPluginUpdateSource(repository: repository))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(version: "1.0.0", updates: ["repository": "https://gitlab.com/example/plugins"]), compile: compile))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(version: "1.0.0", updates: ["repository": repository, "path": "../up"]), compile: compile))
        let plain = try LoomPluginPackage(files: files(version: "1.0.0", updates: nil), compile: compile)
        XCTAssertNotEqual(plain.manifest, package.manifest)
        XCTAssertEqual(plain.manifest.withoutUpdateSource, package.manifest.withoutUpdateSource)
    }

    func testIndexParsingEnforcesFormatCapsAndRepository() throws {
        let source = LoomPluginUpdateSource(repository: repository)
        let github = try XCTUnwrap(LoomPluginUpdateFeed(source: source, override: nil))
        let bytes = Data(repeating: 1, count: 10)
        let entries = try LoomPluginUpdateIndex.entries(index([entry("1.2.0", bytes)]), feed: github)
        XCTAssertEqual(entries[id]?.version.description, "1.2.0")
        XCTAssertEqual(entries[id]?.size, 10)
        var big = entry("1.2.0", bytes)
        big["size"] = LoomPluginPackage.maxArchive + 1
        var overOld = entry("1.2.0", bytes)
        overOld["size"] = LoomPluginBudget.initial.packageBytes + 1
        var large = entry("1.2.0", bytes, engine: "1.8.0")
        large["size"] = LoomPluginBudget.doubled.packageBytes
        XCTAssertEqual(try LoomPluginUpdateIndex.entries(index([large]), feed: github)[id]?.size, 16 << 20)
        var badHash = entry("1.2.0", bytes)
        badHash["sha256"] = String(repeating: "A", count: 64)
        var badID = entry("1.2.0", bytes)
        badID["id"] = "Not An Id"
        let rejected: [Data] = [
            try index([entry("1.2.0", bytes)], format: 2),
            try index([entry("1.2.0", bytes), entry("1.3.0", bytes)]),
            try index([entry("1.2.0", bytes, url: "https://github.com/other/plugins/releases/download/v1/x.loomplugin")]),
            try index([big]), try index([overOld]), try index([badHash]), try index([badID]),
            Data("{\"format\": 1}".utf8), Data("not json".utf8),
            try index((0...LoomPluginUpdateIndex.entryLimit).map { i in
                var item = entry("1.0.0", bytes)
                item["id"] = "org.example.p\(i)"
                return item
            }),
            Data(repeating: 32, count: LoomPluginUpdateIndex.byteLimit + 1)
        ]
        for data in rejected {
            XCTAssertThrowsError(try LoomPluginUpdateIndex.entries(data, feed: github))
        }
        XCTAssertNil(LoomPluginUpdateFeed(source: nil, override: nil))
        XCTAssertNil(LoomPluginUpdateFeed(source: LoomPluginUpdateSource(repository: "https://gitlab.com/a/b"), override: nil))
        let local = try XCTUnwrap(LoomPluginUpdateFeed(source: nil, override: URL(fileURLWithPath: "/tmp/feed/index.json")))
        XCTAssertEqual(local.packageURL("updates.loomplugin")?.path, "/tmp/feed/updates.loomplugin")
        XCTAssertNil(local.packageURL("../updates.loomplugin"))
        XCTAssertNil(local.packageURL("file:///etc/updates.loomplugin"))
        XCTAssertNil(github.packageURL("updates.loomplugin"))
    }

    func testScheduleWaitsAfterLaunchRepeatsEveryHourAndRetriesWhileUnavailable() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(LoomPluginUpdater.firstDelay(now: now, lastCheck: nil), 30)
        XCTAssertEqual(LoomPluginUpdater.firstDelay(now: now, lastCheck: now.addingTimeInterval(-600)), 300)
        XCTAssertEqual(LoomPluginUpdater.firstDelay(now: now, lastCheck: now.addingTimeInterval(-7200)), 30)
        XCTAssertEqual(LoomPluginUpdater.firstDelay(now: now, lastCheck: now.addingTimeInterval(600)), 30)

        let setup = try installed()
        let network = FakeNetwork()
        network.responses[feed] = try index([])
        var clock = now
        var timers: [(delay: TimeInterval, work: () -> Void)] = []
        let updates = updater(setup, network: network, after: { delay, work in
            timers.append((delay, work))
            return {}
        }, now: { clock })
        updates.start()
        XCTAssertEqual(timers.map(\.delay), [30])
        timers.removeFirst().work()
        XCTAssertEqual(timers.map(\.delay), [LoomPluginUpdater.interval])
        XCTAssertEqual(setup.registry.lastUpdateCheck, now)
        let drained = expectation(description: "check")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(network.requested, [feed])

        setup.runtime.setAvailable(false)
        clock = now.addingTimeInterval(LoomPluginUpdater.interval)
        timers.removeFirst().work()
        XCTAssertEqual(timers.map(\.delay), [LoomPluginUpdater.retryDelay])
        XCTAssertEqual(network.requested.count, 1)
        setup.runtime.setAvailable(true)

        try setup.registry.setAutomaticUpdates(false)
        timers.removeFirst().work()
        XCTAssertEqual(timers.map(\.delay), [LoomPluginUpdater.interval])
        XCTAssertEqual(network.requested.count, 1)
        try setup.registry.setAutomaticUpdates(true)
        updates.automaticUpdatesChanged()
        XCTAssertEqual(timers.last?.delay, LoomPluginUpdater.launchDelay)
    }

    func testSilentUpdateReviewNeededNewerAppAndForeignSigner() throws {
        let setup = try installed(grants: ["store", "clipboard"])
        try setup.registry.revoke("clipboard", plugin: id)
        try setup.registry.setAutoUpdate(true, plugin: id)
        let network = FakeNetwork()
        let updates = updater(setup, network: network)

        let quiet = try archive(files(version: "1.0.1", grants: ["store", "clipboard"]), key: setup.key)
        let quietURL = "\(repository)/releases/download/v1.0.1/updates-1.0.1.loomplugin"
        network.responses[feed] = try index([entry("1.0.1", quiet)])
        network.responses[quietURL] = quiet
        XCTAssertEqual(check(updates), [id: .updated(try LoomPluginVersion("1.0.1"))])
        XCTAssertEqual(network.requested, [feed, quietURL])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.1")
        XCTAssertEqual(setup.registry.record(id)?.grants, ["store"])

        XCTAssertEqual(check(updates), [id: .upToDate])

        let wider = try archive(files(version: "1.1.0", grants: ["store", "clipboard", "notifications"]), key: setup.key)
        network.responses[feed] = try index([entry("1.1.0", wider)])
        network.responses["\(repository)/releases/download/v1.1.0/updates-1.1.0.loomplugin"] = wider
        XCTAssertEqual(check(updates), [id: .needsReview(try LoomPluginVersion("1.1.0"))])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.1")
        XCTAssertEqual(setup.registry.record(id)?.availableUpdate, LoomPluginAvailableUpdate(version: try LoomPluginVersion("1.1.0")))
        network.requested = []
        XCTAssertEqual(check(updates), [id: .needsReview(try LoomPluginVersion("1.1.0"))])
        XCTAssertEqual(network.requested, [feed])

        let review = expectation(description: "review")
        updates.reviewPackage(id) { result in
            XCTAssertEqual((try? result.get())?.manifest.version.description, "1.1.0")
            review.fulfill()
        }
        wait(for: [review], timeout: 20)

        let future = try archive(files(version: "2.0.0"), key: setup.key)
        network.responses[feed] = try index([entry("2.0.0", future, engine: "99.0.0")])
        XCTAssertEqual(check(updates), [id: .needsNewerApp(version: try LoomPluginVersion("2.0.0"), engine: try LoomPluginVersion("99.0.0"))])
        XCTAssertEqual(setup.registry.record(id)?.availableUpdate?.needsNewerApp, true)
        let refused = expectation(description: "refused")
        updates.reviewPackage(id) { result in
            guard case let .failure(error) = result, let tooOld = error as? LoomPluginEngineTooOld else { return XCTFail("\(result)") }
            XCTAssertEqual(tooOld.required.description, "99.0.0")
            XCTAssertEqual(tooOld.plugin, "Updates 2.0.0")
            refused.fulfill()
        }
        wait(for: [refused], timeout: 20)

        let foreign = try archive(files(version: "3.0.0"), key: Curve25519.Signing.PrivateKey())
        let foreignURL = "\(repository)/releases/download/v3.0.0/updates-3.0.0.loomplugin"
        network.responses[feed] = try index([entry("3.0.0", foreign)])
        network.responses[foreignURL] = foreign
        guard case .failed? = check(updates)[id] else { return XCTFail("a package signed by another key must not install") }

        let tampered = try archive(files(version: "3.0.0"), key: setup.key)
        network.responses[feed] = try index([entry("3.0.0", quiet)])
        network.responses[foreignURL] = tampered
        guard case .failed? = check(updates)[id] else { return XCTFail("a package with another SHA-256 must not install") }
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.1")

        network.responses[feed] = try index([entry("1.0.1", quiet)])
        XCTAssertEqual(check(updates), [id: .upToDate])
        XCTAssertNil(setup.registry.record(id)?.availableUpdate)
    }

    func testAutomaticChecksSkipOptedOutUnsignedAndChangedBotPlugins() throws {
        let bot = ["username": "example_bot", "origin": "https://app123.tgcloud.ai", "key": String(repeating: "a", count: 32)]
        let setup = try installed(grants: ["bot.call"], bot: bot)
        let network = FakeNetwork()
        let updates = updater(setup, network: network)
        try setup.registry.setAutoUpdate(false, plugin: id)
        XCTAssertEqual(check(updates), [:])
        XCTAssertTrue(network.requested.isEmpty)

        var moved = bot
        moved["username"] = "other_bot"
        let next = try archive(files(version: "1.0.1", grants: ["bot.call"], bot: moved), key: setup.key)
        network.responses[feed] = try index([entry("1.0.1", next)])
        network.responses["\(repository)/releases/download/v1.0.1/updates-1.0.1.loomplugin"] = next
        XCTAssertEqual(check(updates, manual: true), [id: .needsReview(try LoomPluginVersion("1.0.1"))])

        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let unsigned = try LoomPluginRegistry(root: temporaryDirectory(), store: { store }, compile: compile)
        let package = try LoomPluginPackage(files: files(version: "1.0.0"), compile: compile)
        try unsigned.install(unsigned.prepare(package, replaceGrants: true), consent: ["store"])
        let runtime = LoomPluginRuntime(registry: unsigned, backend: { nil }, isPeerVisible: { _ in true })
        let unsignedUpdates = LoomPluginUpdater(runtime: runtime, verifier: setup.trust.verifier, compile: compile, importModel: nil,
                                                fetch: network.fetch, after: { _, _ in {} }, feedOverride: nil)
        XCTAssertFalse(unsignedUpdates.isUpdatable(try XCTUnwrap(unsigned.record(id))))
        XCTAssertEqual(check(unsignedUpdates, manual: true), [:])
    }

    func testLocalFileFeedInstallsEndToEnd() throws {
        let setup = try installed()
        let folder = try temporaryDirectory()
        let next = try archive(files(version: "1.0.1"), key: setup.key)
        try next.write(to: folder.appendingPathComponent("updates-1.0.1.loomplugin"))
        try index([entry("1.0.1", next, url: "updates-1.0.1.loomplugin")]).write(to: folder.appendingPathComponent("index.json"))
        let override = LoomPluginUpdater.environmentFeed(["TG_PLUGIN_UPDATE_FEED": folder.appendingPathComponent("index.json").path])
        XCTAssertEqual(override?.isFileURL, true)
        let updates = LoomPluginUpdater(runtime: setup.runtime, verifier: setup.trust.verifier, compile: compile, importModel: nil,
                                        after: { _, _ in {} }, feedOverride: override)
        XCTAssertEqual(updates.sourceName(try XCTUnwrap(setup.registry.record(id))), override?.absoluteString)
        XCTAssertEqual(check(updates), [id: .updated(try LoomPluginVersion("1.0.1"))])
        XCTAssertEqual(setup.registry.record(id)?.manifest.version.description, "1.0.1")
    }

    func testNewerEngineAsksToUpdateTelegramAndDetailsShowUpdateRows() throws {
        _ = NSApplication.shared
        let setup = try installed()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 560), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let templates = ["Plugins.UpdateTelegramTitle": "Update Telegram to install %@",
                         "Plugins.UpdateTelegramDetail": "It needs plugin engine %1$@, and this version of Telegram has %2$@."]
        let interface = LoomPluginInterface(runtime: setup.runtime, parent: window, placementFile: try temporaryDirectory().appendingPathComponent("panels.json"),
                                            theme: { .light }, compile: compile, trust: setup.trust, localize: { templates[$0] ?? $0 },
                                            dock: { _, _ in false })
        defer { interface.dismiss() }
        var asked: (String, String)?
        interface.confirmAppUpdate = { asked = ($0, $1) }
        let future = try archive(files(version: "9.0.0", engine: "99.0.0"), key: setup.key)
        let repository = LoomPluginRepository(base: URL(string: "https://plugins.example.com")!, verify: try XCTUnwrap(setup.trust.official)) { _, _, complete in
            complete(.success(future))
            return {}
        }
        let digest = LoomPluginPackage.hash(try LoomPluginArchive.files(future))
        interface.download(.init(id: id, name: "Updates", author: "Example", version: try LoomPluginVersion("9.0.0"), digest: digest), from: repository)
        let deadline = Date(timeIntervalSinceNow: 5)
        while asked == nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(asked?.0, "Update Telegram to install Updates")
        XCTAssertEqual(asked?.1, "It needs plugin engine 99.0.0, and this version of Telegram has \(LoomPluginVersion.current).")
        XCTAssertEqual(interface.appUpdateRequest(LoomPluginEngineTooOld(required: try LoomPluginVersion("2.0.0"), engine: .current)).heading,
                       "Plugins.UpdateTelegramTitleAny")

        try setup.registry.setAvailableUpdate(LoomPluginAvailableUpdate(version: try LoomPluginVersion("2.0.0"), minimumEngineVersion: try LoomPluginVersion("99.0.0")),
                                              plugin: id, digest: try XCTUnwrap(setup.registry.record(id)).digest)
        interface.handleSettingsAction("details", args: [.string(id)])
        var state = interface.settingsState()
        XCTAssertEqual(state["updatable"], .bool(true))
        let view = LoomPluginInterface.view("plugin.details", theme: .light, state: state, size: NSSize(width: 420, height: 1600))
        view.updateNow()
        XCTAssertNotNil(view.element(id: "updateApp:\(id)"))
        XCTAssertNil(view.element(id: "reviewUpdate:\(id)"))
        XCTAssertNotNil(view.element(id: "autoUpdate:\(id)"))
        XCTAssertNotNil(view.element(id: "checkUpdates:\(id)"))
        var opened = false
        interface.openAppUpdate = { opened = true }
        interface.handleSettingsAction("updateApp", args: [.string(id)])
        XCTAssertTrue(opened)

        try setup.registry.setAvailableUpdate(LoomPluginAvailableUpdate(version: try LoomPluginVersion("2.0.0")), plugin: id,
                                              digest: try XCTUnwrap(setup.registry.record(id)).digest)
        interface.handleSettingsAction("autoUpdate", args: [.string(id)])
        XCTAssertEqual(setup.registry.record(id)?.autoUpdate, false)
        state = interface.settingsState()
        let review = LoomPluginInterface.view("plugin.details", theme: .light, state: state, size: NSSize(width: 420, height: 1600))
        review.updateNow()
        XCTAssertNotNil(review.element(id: "reviewUpdate:\(id)"))
        XCTAssertNil(review.element(id: "updateApp:\(id)"))
        let settings = LoomPluginInterface.view("plugin.settings", theme: .light, state: state, size: NSSize(width: 560, height: 1600))
        settings.updateNow()
        XCTAssertNotNil(settings.element(id: "autoUpdates"))
        XCTAssertNotNil(settings.element(id: "availableUpdate:\(id)"))
    }
}
