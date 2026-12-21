import AppKit
import CryptoKit
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
@_spi(LoomTools) import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

@available(macOS 10.15, *)
final class PluginUpdateTests: PluginUpdateTestCase {
    private let repository = "https://github.com/example/plugins"

    private func files(version: String, grants: [String] = ["store"], engine: String = "1.0.0", bot: [String: String]? = nil,
                       updates: [String: String]? = ["repository": "https://github.com/example/plugins"]) throws -> [String: Data] {
        try updateFiles(version: version, grants: grants, engine: engine, bot: bot, updates: updates)
    }

    private func entry(_ version: String, _ bytes: Data, engine: String = "1.0.0", url: String? = nil) -> [String: Any] {
        ["id": id, "version": version, "minimumEngineVersion": engine,
         "url": url ?? "\(repository)/releases/download/v\(version)/updates-\(version).loomplugin",
         "sha256": LoomPluginPackage.sha256Hex(bytes), "size": bytes.count]
    }

    private func index(_ entries: [[String: Any]], format: Int = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["format": format, "plugins": entries], options: [.sortedKeys])
    }

    private func installed(version: String = "1.0.0", grants: [String] = ["store"], bot: [String: String]? = nil) throws -> Setup {
        try installedUpdate({ try files(version: version, grants: grants, bot: bot) }, grants: grants)
    }

    private func updater(_ setup: Setup, network: FakeNetwork, override: URL? = nil,
                         after: @escaping LoomPluginUpdater.After = { _, _ in {} }, now: @escaping () -> Date = Date.init) -> LoomPluginUpdater {
        LoomPluginUpdater(runtime: setup.runtime, verifier: setup.trust.verifier, compile: compile, importModel: nil,
                          fetch: network.fetch, after: after, now: now, feedOverride: override)
    }

    func testSourceAcceptsOnlyGitHubRepositoriesAndReleaseAssets() throws {
        let source = LoomPluginUpdateSource(repository: repository, path: nil)
        XCTAssertTrue(source.isValid)
        XCTAssertEqual(source.feedURL?.absoluteString, feed)
        XCTAssertEqual(LoomPluginUpdateSource(repository: repository, path: "plugins/terminal").feedURL?.absoluteString,
                       "https://raw.githubusercontent.com/example/plugins/HEAD/plugins/terminal/index.json")
        XCTAssertEqual(LoomPluginUpdateSource(repository: repository, path: "plugins/terminal").displayName, "github.com/example/plugins/plugins/terminal")
        for invalid in ["http://github.com/example/plugins", "https://example.invalid/example/plugins", "https://github.com/example",
                        "https://github.com/example/plugins/", "https://github.com/example/plugins.git", "https://github.com/-example/plugins",
                        "https://github.com/example/plugins?x=1", "https://github.com/example/../plugins", "https://user@github.com/example/plugins",
                        "https://github.com:8443/example/plugins", "https://github.com/exa mple/plugins"] {
            XCTAssertFalse(LoomPluginUpdateSource(repository: invalid, path: nil).isValid, invalid)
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
        let package = try LoomPluginPackage(files: files(version: "1.0.0"), compile: compile)
        XCTAssertEqual(package.manifest.updates, source)
        XCTAssertThrowsError(try LoomPluginPackage(files: files(version: "1.0.0", updates: ["repository": "https://example.invalid/example/plugins"]), compile: compile))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(version: "1.0.0", updates: ["repository": repository, "path": "../up"]), compile: compile))
        let plain = try LoomPluginPackage(files: files(version: "1.0.0", updates: nil), compile: compile)
        XCTAssertNotEqual(plain.manifest, package.manifest)
        XCTAssertEqual(plain.manifest.withoutUpdateSource, package.manifest.withoutUpdateSource)
    }

    func testIndexParsingEnforcesFormatCapsAndRepository() throws {
        let source = LoomPluginUpdateSource(repository: repository, path: nil)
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
        XCTAssertNil(LoomPluginUpdateFeed(source: LoomPluginUpdateSource(repository: "https://example.invalid/a/b", path: nil), override: nil))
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
        let updates = updater(setup, network: network, after: { timers.append(($0, $1)); return {} }, now: { clock })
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
        let unsigned = try LoomPluginRegistry(root: pluginTestDirectory(), store: { store }, compile: compile)
        let package = try LoomPluginPackage(files: files(version: "1.0.0"), compile: compile)
        try unsigned.install(unsigned.prepare(package, replaceGrants: true), consent: ["store"])
        let runtime = LoomPluginRuntime(registry: unsigned, backend: { nil }, isPeerVisible: { _ in true })
        let unsignedUpdates = LoomPluginUpdater(runtime: runtime, verifier: setup.trust.verifier, compile: compile, importModel: nil,
                                                fetch: network.fetch, after: { _, _ in {} }, feedOverride: nil)
        XCTAssertFalse(unsignedUpdates.isUpdatable(try XCTUnwrap(unsigned.record(id))))
        XCTAssertEqual(check(unsignedUpdates, manual: true), [:])
    }

    func testLocalFileFeedAndNewerEngineAppUpdatePrompt() throws {
        let setup = try installed()
        let folder = try pluginTestDirectory()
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

        _ = NSApplication.shared
        let window = pluginTestWindow(NSRect(x: 0, y: 0, width: 420, height: 560))
        defer { window.close() }
        let templates = ["Plugins.UpdateTelegramTitle": "Update Telegram to install %@",
                         "Plugins.UpdateTelegramDetail": "It needs plugin engine %1$@, and this version of Telegram has %2$@."]
        let interface = LoomPluginInterface(runtime: setup.runtime, parent: window, placementFile: try pluginTestDirectory().appendingPathComponent("panels.json"),
                                            theme: { .light }, compile: compile, trust: setup.trust, localize: { templates[$0] ?? $0 }, dock: { _, _ in false })
        defer { interface.dismiss() }
        var asked: (String, String)?
        interface.confirmAppUpdate = { asked = ($0, $1) }
        let future = try archive(files(version: "9.0.0", engine: "99.0.0"), key: setup.key)
        let repository = LoomPluginRepository(base: URL(string: "https://plugins.example.com")!, verify: try XCTUnwrap(setup.trust.official)) { _, _, c in c(.success(future)); return {} }
        let digest = LoomPluginPackage.hash(try LoomPluginArchive.files(future))
        interface.download(.init(id: id, name: "Updates", author: "Example", version: try LoomPluginVersion("9.0.0"), digest: digest), from: repository)
        let deadline = Date(timeIntervalSinceNow: 5)
        while asked == nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(asked?.0, "Update Telegram to install Updates")
        XCTAssertEqual(asked?.1, "It needs plugin engine 99.0.0, and this version of Telegram has \(LoomPluginVersion.current).")
        XCTAssertEqual(interface.appUpdateRequest(LoomPluginEngineTooOld(required: try LoomPluginVersion("2.0.0"), engine: .current)).heading, "Plugins.UpdateTelegramTitleAny")
        var opened = false
        interface.openAppUpdate = { opened = true }
        interface.handleSettingsAction("updateApp", args: [.string(id)])
        XCTAssertTrue(opened)
        interface.handleSettingsAction("autoUpdate", args: [.string(id)])
        XCTAssertEqual(setup.registry.record(id)?.autoUpdate, false)
    }
}
