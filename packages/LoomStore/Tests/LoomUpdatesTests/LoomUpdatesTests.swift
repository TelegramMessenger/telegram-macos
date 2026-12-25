import Foundation
#if os(Windows)
import WinSDK
#endif
import LoomCompiler
import LoomCore
@testable import LoomUpdates
import XCTest

private let abi = String(repeating: "a", count: 64)
private func compile(_ source: String) throws -> Data { try LoomCompiler.compile(source, trust: .app).encoded() }
private func json(_ value: Any) -> Data { (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data() }

private func zip(_ entries: [(String, Data)]) -> Data {
    var body = Data(), directory = Data()
    func short(_ v: Int, _ d: inout Data) { d.append(contentsOf: [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)]) }
    func word(_ v: Int, _ d: inout Data) { for s in [0, 8, 16, 24] { d.append(UInt8((v >> s) & 0xff)) } }
    for (name, data) in entries {
        let nb = Data(name.utf8), offset = body.count
        word(0x0403_4b50, &body); short(20, &body); short(0, &body); short(0, &body); short(0, &body); short(0x21, &body)
        word(0, &body); word(data.count, &body); word(data.count, &body); short(nb.count, &body); short(0, &body); body.append(nb); body.append(data)
        word(0x0201_4b50, &directory); short(0x0314, &directory); short(20, &directory); short(0, &directory); short(0, &directory)
        short(0, &directory); short(0x21, &directory); word(0, &directory); word(data.count, &directory); word(data.count, &directory)
        short(nb.count, &directory); short(0, &directory); short(0, &directory); short(0, &directory); short(0, &directory)
        word(0, &directory); word(offset, &directory); directory.append(nb)
    }
    var out = body + directory
    word(0x0605_4b50, &out); short(0, &out); short(0, &out); short(entries.count, &out); short(entries.count, &out)
    word(directory.count, &out); word(body.count, &out); short(0, &out)
    return out
}

private struct UpdateSigner {
    var publicKey = Data((0 ..< 32).map { _ in UInt8.random(in: .min ... .max) })

    func signature(for content: Data) -> Data {
        Data(LoomUpdateFormat.sha256(publicKey + content).utf8)
    }
}

private final class Probe {
    let released: XCTestExpectation
    init(_ released: XCTestExpectation) { self.released = released }
    deinit { released.fulfill() }
}

@available(macOS 10.15, *)
private final class Fixture {
    let root: URL, bundles: URL, directory: URL
    let key = UpdateSigner()
    var publicKey: String { key.publicKey.base64EncodedString() }
    var problems: [String] = [], changes: [Set<String>] = []
    static let screen = "state title = \"\"\nstate count = 0\nVStack { Text(title) }"
    static let revisedSource = "state title = \"\"\nstate count = 0\nstate extra = 1\nVStack { Text(title); Text(\"new\") }"

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-updates-\(UUID().uuidString)", isDirectory: true)
        bundles = root.appendingPathComponent("Resources", isDirectory: true)
        directory = root.appendingPathComponent("Telegram Loom Updates", isDirectory: true)
        for (pkg, id, src) in [("ChatUI", "chat.info", Fixture.screen), ("ChatUI", "chat.row", Fixture.screen),
                               ("AuthUI", "auth.phone", Fixture.screen), ("WalletUI", "wallet.send", "meta sensitive = true\n" + Fixture.screen)] {
            try bundled(pkg, id, try compile(src))
        }
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    func bundled(_ pkg: String, _ id: String, _ data: Data) throws {
        let folder = bundles.appendingPathComponent("\(pkg)_\(pkg).bundle/Contents/Resources/Loom", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(id + ".loomb"))
    }

    var verify: LoomUpdateStore.Verify {
        { content, signature, key in UpdateSigner(publicKey: key).signature(for: content) == signature }
    }

    func configuration(flavour: String = "beta", appBuild: String = "283600", abi: String = abi) -> LoomUpdateStore.Configuration {
        LoomUpdateStore.Configuration(flavour: flavour, appBuild: appBuild, abi: abi, publicKey: publicKey, directory: directory, bundles: bundles)!
    }

    func store(_ config: LoomUpdateStore.Configuration? = nil) -> LoomUpdateStore {
        let s = LoomUpdateStore(configuration: config ?? configuration(), verify: verify)
        s.guardSeconds = 0
        s.onProblem = { [weak self] in self?.problems.append($0) }
        s.onChange = { [weak self] in self?.changes.append($0) }
        s.activateNow()
        return s
    }

    func manifest(revision: Int64, files: [String: Data], flavour: String = "beta", appBuild: String = "283600", abi: String = abi,
                  added: Set<String> = [], strings: [String: String] = [:], skins: [String: (Data, Data)] = [:]) -> Data {
        var obj: [String: Any] = [
            "format": "telegram-loom-update-v1", "kind": "update", "flavour": flavour, "appBuild": appBuild, "revision": revision, "abi": abi,
            "revert": files.isEmpty && skins.isEmpty, "commit": "0123456789", "createdAt": "2026-11-29T00:00:00Z",
            "files": files.keys.sorted().map { id -> [String: Any] in
                var e: [String: Any] = ["id": id, "sha256": LoomUpdateFormat.sha256(files[id]!), "size": files[id]!.count]
                if added.contains(id) { e["added"] = true }
                return e
            },
        ]
        if !strings.isEmpty { obj["strings"] = strings }
        if !skins.isEmpty { obj["skins"] = skins.keys.sorted().map { ["id": $0, "sha256": LoomUpdateFormat.sha256(skins[$0]!.0), "size": skins[$0]!.0.count] } }
        return json(obj)
    }

    func archive(revision: Int64, files: [String: Data], skins: [String: (Data, Data)] = [:], manifest: Data? = nil) -> Data {
        var members = [("manifest.json", manifest ?? self.manifest(revision: revision, files: files, skins: skins))] + files.keys.sorted().map { ($0 + ".loomb", files[$0]!) }
        for id in skins.keys.sorted() { members += [("skins/\(id).tgskin", skins[id]!.0), ("skins/\(id).tgskin.sig", skins[id]!.1)] }
        return zip(members)
    }

    func update(_ archive: Data, revision: Int64, message: Int32 = 77, signer: UpdateSigner? = nil) throws -> LoomUpdateIndex.Update {
        LoomUpdateIndex.Update(revision: revision, message: message, size: archive.count, sha256: LoomUpdateFormat.sha256(archive),
                               signature: (signer ?? key).signature(for: archive), revert: false)
    }

    @discardableResult
    func install(_ store: LoomUpdateStore, revision: Int64 = 10, files: [String: Data], skins: [String: (Data, Data)] = [:],
                 manifest: Data? = nil, signer: UpdateSigner? = nil) throws -> LoomUpdateStore.Installation {
        let a = archive(revision: revision, files: files, skins: skins, manifest: manifest)
        return try store.install(archive: a, update: try update(a, revision: revision, signer: signer))
    }

    func index(_ builds: [[String: Any]], signer: UpdateSigner? = nil, flavour: String? = "beta", sequence: Int64 = 1) throws -> Data {
        var obj: [String: Any] = ["format": "telegram-loom-index-v1", "updatedAt": "2026-11-29T00:00:00Z", "builds": builds]
        if let flavour { obj["flavour"] = flavour; obj["sequence"] = sequence }
        let content = json(obj) + Data([0x0a])
        let sig = (signer ?? key).signature(for: content).base64EncodedString()
        return content + Data("<!-- telegram-loom-signature:\nedSignature: \(sig)\nlength: \(content.count)\n-->\n".utf8)
    }

    func entry(_ archive: Data, revision: Int64, flavour: String = "beta", appBuild: String = "283600", abi: String = abi, message: Int32 = 77,
               baseline: Data? = nil, sources: Data? = nil, sourcesSigner: UpdateSigner? = nil) throws -> [String: Any] {
        var upd: [String: Any] = ["revision": revision, "message": Int(message), "size": archive.count, "sha256": LoomUpdateFormat.sha256(archive),
                                  "signature": key.signature(for: archive).base64EncodedString(), "revert": false]
        if let sources {
            upd["sources"] = ["revision": revision, "message": 89, "size": sources.count, "sha256": LoomUpdateFormat.sha256(sources),
                              "signature": (sourcesSigner ?? key).signature(for: sources).base64EncodedString()]
        }
        var out: [String: Any] = ["flavour": flavour, "appBuild": appBuild, "abi": abi, "update": upd]
        if let baseline { out["baseline"] = try baselineEntry(baseline)["baseline"] }
        return out
    }

    func baselineEntry(_ archive: Data, flavour: String = "beta", abi: String = abi, signer: UpdateSigner? = nil) throws -> [String: Any] {
        ["flavour": flavour, "appBuild": "283600", "abi": abi,
         "baseline": ["message": 88, "size": archive.count, "sha256": LoomUpdateFormat.sha256(archive),
                      "signature": (signer ?? key).signature(for: archive).base64EncodedString(), "commit": "0123456789", "screens": 2]]
    }

    func sourcesArchive(kind: String = "baseline", revision: Int64 = 0, flavour: String = "beta", appBuild: String = "283600",
                        rowSHA: String? = nil, files: [String: Data]? = nil) throws -> Data {
        let folder = "sources/packages/ChatUI/Sources/ChatUI/Loom/"
        let manifestFiles: [[String: Any]]
        if let files {
            manifestFiles = files.keys.sorted().map { ["id": $0, "sha256": LoomUpdateFormat.sha256(files[$0]!), "size": files[$0]!.count] }
        } else {
            let b = bundles.appendingPathComponent("ChatUI_ChatUI.bundle/Contents/Resources/Loom", isDirectory: true)
            let info = try Data(contentsOf: b.appendingPathComponent("chat.info.loomb")), row = try Data(contentsOf: b.appendingPathComponent("chat.row.loomb"))
            manifestFiles = [["id": "chat.info", "sha256": LoomUpdateFormat.sha256(info), "size": info.count],
                             ["id": "chat.row", "sha256": rowSHA ?? LoomUpdateFormat.sha256(row), "size": row.count]]
        }
        let manifest = json([
            "format": "telegram-loom-sources-v1", "kind": kind, "flavour": flavour, "appBuild": appBuild, "revision": revision, "abi": abi,
            "commit": kind == "baseline" ? "0123456789abcdef" : "fedcba9876543210", "createdAt": "2026-12-01T00:00:00Z", "files": manifestFiles,
            "sources": ["packages/ChatUI/Sources/ChatUI/Loom/chat.info.loom", "packages/ChatUI/Sources/ChatUI/Loom/chat.row.loom"],
        ])
        var members: [(String, Data)] = [
            ("manifest.json", manifest),
            (folder + "chat.info.loom", Data((kind == "baseline" ? Fixture.screen : Fixture.revisedSource).utf8)),
            (folder + "chat.row.loom", Data(Fixture.screen.utf8)),
            (folder + "components.loom", Data("component Row() { Text(\"\") }".utf8)),
        ]
        if kind == "baseline" {
            members += [(folder + "chat.info.mock.json", Data("{}".utf8)), (folder + "chat.info.test.loom", Data("test \"x\" { }".utf8)),
                        ("sources/packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom", Data("component X() { Text(\"\") }".utf8))]
        }
        return zip(members)
    }
}

private final class FakeChannel: LoomUpdateChannel {
    struct Post { let message: Int32; let name: String; let caption: String; let data: Data; var size: Int? }
    var posts: [Post] = [], archives: [Int32: Data] = [:], downloads: [URL] = [], indexDownloads: [URL] = [], queries: [String] = []
    var searchFindsTags = true, unsearchable: Set<Int32> = []
    var holdSearch: (() -> () -> Void)?, holdUpdate: ((@escaping (URL?) -> Void) -> () -> Void)?
    private var next: Int32 = 1000

    var index: Data? {
        get { posts.last { $0.name == "loom-index-beta.json" }?.data }
        set { posts.removeAll { $0.name == "loom-index-beta.json" }; if let v = newValue { post("loom-index-beta.json", caption: "#loomindex_beta", data: v) } }
    }

    @discardableResult
    func post(_ name: String, caption: String, data: Data, size: Int? = nil) -> Int32 {
        next += 1; posts.append(Post(message: next, name: name, caption: caption, data: data, size: size)); return next
    }

    func documents(matching query: String, limit: Int, _ completion: @escaping ([LoomChannelDocument]?) -> Void) -> () -> Void {
        queries.append(query)
        if let holdSearch { return holdSearch() }
        let found = posts.filter { query.isEmpty || (searchFindsTags && !unsearchable.contains($0.message) && $0.caption.contains(query)) }
        completion(found.sorted { $0.message > $1.message }.prefix(limit).map { LoomChannelDocument(message: $0.message, name: $0.name, size: $0.size ?? $0.data.count) })
        return {}
    }

    func fetchArchive(message: Int32, _ completion: @escaping (URL?) -> Void) -> () -> Void {
        if message == 77, let holdUpdate { return holdUpdate(completion) }
        guard let data = archives[message] ?? posts.first(where: { $0.message == message })?.data else { completion(nil); return {} }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tg-update-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("archive.zip")
        try? data.write(to: url)
        if archives[message] != nil || posts.contains(where: { $0.message == message && !$0.name.hasPrefix("loom-index") }) { downloads.append(url) } else { indexDownloads.append(url) }
        completion(url)
        return {}
    }
}

@available(macOS 10.15, *)
final class LoomUpdatesTests: XCTestCase {
    private var fixture: Fixture!
    override func setUpWithError() throws { fixture = try Fixture() }
    override func tearDown() { fixture = nil }
    private var changedScreen: Data { get throws { try compile(Fixture.revisedSource) } }

    private func awaitValue<T>(_ name: String, _ start: (@escaping (T) -> Void) -> Void) -> T? {
        let done = expectation(description: name); var result: T?
        start { result = $0; done.fulfill() }
        wait(for: [done], timeout: 10); return result
    }
    private func checked(_ u: LoomUpdater) -> LoomUpdater.Outcome? { awaitValue("check") { u.check(completion: $0) } }
    private func makeSources(_ ch: FakeChannel, dir: URL? = nil) -> LoomBaselineSources {
        LoomBaselineSources(configuration: fixture.configuration(), directory: dir ?? fixture.root.appendingPathComponent("Telegram Loom Sources", isDirectory: true),
                            channel: ch, verify: fixture.verify, deliver: { $0() })
    }
    private func resolved(_ s: LoomBaselineSources, served: [String: String]) -> Result<LoomBaselineSources.Catalog, LoomBaselineSources.Failure>? {
        awaitValue("sources") { _ = s.sources(served: served, $0) }
    }
    private func fetched(_ s: LoomBaselineSources) -> Result<LoomBaselineSources.Catalog, LoomBaselineSources.Failure>? {
        var steps: [LoomBaselineSources.Step] = []
        let out: Result<LoomBaselineSources.Catalog, LoomBaselineSources.Failure>? = awaitValue("fetch") { d in _ = s.fetch(progress: { steps.append($0) }, completion: d) }
        if case .success = out { XCTAssertEqual(steps.first, .index) }
        return out
    }
    private func failure(of s: LoomBaselineSources) -> LoomBaselineSources.Failure? { if case let .failure(f)? = fetched(s) { return f }; return nil }
    private func cached(_ s: LoomBaselineSources) -> LoomBaselineSources.Catalog? { awaitValue("cached") { s.cached($0) } ?? nil }

    func testInstallRelaunchDowngradeAndRevert() throws {
        let store = fixture.store(), screen = try changedScreen
        XCTAssertNil(store.binary(id: "chat.info"))
        let inst = try fixture.install(store, revision: 10, files: ["chat.info": screen])
        XCTAssertEqual(inst.changed, ["chat.info"]); XCTAssertEqual(inst.accepted, ["chat.info"])
        XCTAssertEqual(store.binary(id: "chat.info"), screen); XCTAssertNil(store.binary(id: "chat.row"))
        XCTAssertEqual(fixture.changes, [["chat.info"]])
        XCTAssertEqual(store.status.revision, 10); XCTAssertEqual(store.status.screenCount, 1); XCTAssertTrue(store.status.rejected.isEmpty)
        let relaunched = fixture.store()
        XCTAssertEqual(relaunched.installedRevision, 10); XCTAssertEqual(relaunched.binary(id: "chat.info"), screen)
        XCTAssertNoThrow(try Document(data: relaunched.binary(id: "chat.info")!, limits: .bundled))
        XCTAssertThrowsError(try fixture.install(store, revision: 10, files: ["chat.info": screen]))
        XCTAssertThrowsError(try fixture.install(store, revision: 9, files: ["chat.row": screen]))
        let revert = try fixture.install(store, revision: 11, files: [:])
        XCTAssertEqual(revert.changed, ["chat.info"]); XCTAssertNil(store.binary(id: "chat.info")); XCTAssertEqual(fixture.store().installedRevision, 11)
    }

    func testSignaturesTamperBuildFlavourAbiAndManifestBoundsAreEnforced() throws {
        let store = fixture.store(), screen = try changedScreen, archive = fixture.archive(revision: 10, files: ["chat.info": screen])
        XCTAssertThrowsError(try store.install(archive: archive, update: try fixture.update(archive, revision: 10, signer: UpdateSigner())))
        var tampered = archive; tampered[tampered.count - 30] ^= 1
        let honest = try fixture.update(archive, revision: 10)
        XCTAssertThrowsError(try store.install(archive: tampered, update: honest))
        XCTAssertThrowsError(try store.install(archive: tampered, update: LoomUpdateIndex.Update(revision: 10, message: 1, size: tampered.count, sha256: LoomUpdateFormat.sha256(tampered), signature: honest.signature, revert: false)))
        XCTAssertThrowsError(try store.install(archive: archive, update: LoomUpdateIndex.Update(revision: 10, message: 1, size: archive.count + 1, sha256: honest.sha256, signature: honest.signature, revert: false)))
        for manifest in [fixture.manifest(revision: 10, files: ["chat.info": screen], appBuild: "283599"),
                         fixture.manifest(revision: 10, files: ["chat.info": screen], flavour: "stable"),
                         fixture.manifest(revision: 10, files: ["chat.info": screen], abi: String(repeating: "b", count: 64)),
                         fixture.manifest(revision: 11, files: ["chat.info": screen])] {
            XCTAssertThrowsError(try fixture.install(store, revision: 10, files: ["chat.info": screen], manifest: manifest))
        }
        let validManifest = fixture.manifest(revision: 10, files: ["chat.info": screen])
        for name in ["../chat.info.loomb", "sub/chat.info.loomb", "notes.txt", ".hidden.loomb", "components.loomb"] {
            let hostile = zip([("manifest.json", validManifest), ("chat.info.loomb", screen), (name, screen)])
            XCTAssertThrowsError(try store.install(archive: hostile, update: try fixture.update(hostile, revision: 10)), name)
        }
        for bad in [zip([("manifest.json", validManifest), ("chat.info.loomb", screen), ("chat.info.loomb", screen)]),
                    zip([("manifest.json", fixture.manifest(revision: 10, files: ["chat.info": screen, "chat.row": screen])), ("chat.info.loomb", screen)]),
                    zip([("manifest.json", validManifest), ("chat.info.loomb", try compile(Fixture.screen))]),
                    fixture.archive(revision: 10, files: ["chat.info": Data(repeating: 1, count: LoomUpdateFormat.maxFile + 1)])] {
            XCTAssertThrowsError(try store.install(archive: bad, update: try fixture.update(bad, revision: 10)))
        }
        XCTAssertEqual(store.installedRevision, 0); XCTAssertNil(store.binary(id: "chat.info"))
    }

    func testScreenValidationFallbackAndExplicitlyAddedScreens() throws {
        let store = fixture.store(), screen = try changedScreen, minimal = try compile("state title = \"\"\nVStack { Text(title) }")
        try fixture.bundled("ChatUI", "chat.junk", try compile(Fixture.screen))
        let sensitive = try compile("meta sensitive = true\n" + Fixture.screen)
        let first = try fixture.install(store, revision: 10, files: [
            "chat.info": screen, "chat.row": minimal, "auth.phone": screen, "wallet.send": sensitive,
            "new.screen": screen, "settings.appupdate": screen, "chat.junk": Data("not bytecode".utf8),
        ])
        XCTAssertEqual(first.accepted, ["chat.info"]); XCTAssertEqual(first.rejected["chat.row"], "missing state: count")
        XCTAssertEqual(first.rejected["auth.phone"], "protected: always from the app bundle")
        XCTAssertEqual(first.rejected["settings.appupdate"], "protected: always from the app bundle")
        XCTAssertEqual(first.rejected["wallet.send"], "sensitive: always from the app bundle")
        XCTAssertEqual(first.rejected["new.screen"], "not in this build")
        XCTAssertTrue(first.rejected["chat.junk"]?.hasPrefix("does not decode") == true)
        XCTAssertEqual(store.servedScreens, ["chat.info"]); XCTAssertEqual(fixture.problems.count, 6); XCTAssertEqual(fixture.store().servedScreens, ["chat.info"])

        let files: [String: Data] = ["chat.info": screen, "news.digest": minimal, "news.unmarked": minimal, "auth.extra": minimal, "wallet.extra": sensitive, "chat.row": minimal]
        let second = try fixture.install(store, revision: 11, files: files, manifest: fixture.manifest(revision: 11, files: files, added: ["news.digest", "auth.extra", "wallet.extra", "chat.row"]))
        XCTAssertEqual(second.accepted, ["chat.info", "news.digest"]); XCTAssertEqual(second.added, ["news.digest"])
        XCTAssertEqual(second.rejected["news.unmarked"], "not in this build")
        XCTAssertEqual(second.rejected["auth.extra"], "protected: always from the app bundle")
        XCTAssertEqual(second.rejected["wallet.extra"], "sensitive: a new screen comes only with an app build")
        XCTAssertEqual(second.rejected["chat.row"], "missing state: count")
        XCTAssertTrue(store.isAdded(id: "news.digest")); XCTAssertFalse(store.isAdded(id: "chat.info"))
        XCTAssertEqual(store.binary(id: "news.digest"), minimal); XCTAssertEqual(second.changed, ["news.digest"])
        let relaunched = fixture.store()
        XCTAssertTrue(relaunched.isAdded(id: "news.digest")); XCTAssertEqual(relaunched.binary(id: "news.digest"), minimal)
        let back = try fixture.install(relaunched, revision: 12, files: [:])
        XCTAssertEqual(back.changed, ["chat.info", "news.digest"]); XCTAssertFalse(relaunched.isAdded(id: "news.digest")); XCTAssertNil(relaunched.binary(id: "news.digest"))
    }

    func testUpdateStringsPersistRevertAndRejectMalformedEntries() throws {
        let store = fixture.store(), files = ["chat.info": try changedScreen]
        for strings in [["bad key": "x"], ["": "x"], ["Key": String(repeating: "x", count: LoomUpdateFormat.maxStringValue + 1)]] {
            XCTAssertThrowsError(try fixture.install(store, revision: 10, files: files, manifest: fixture.manifest(revision: 10, files: files, strings: strings)))
        }
        var obj = try JSONSerialization.jsonObject(with: fixture.manifest(revision: 10, files: files)) as! [String: Any]
        obj["strings"] = ["Key": 7]
        XCTAssertThrowsError(try fixture.install(store, revision: 10, files: files, manifest: json(obj)))
        XCTAssertEqual(store.installedRevision, 0); XCTAssertNil(store.string("Key"))

        var notified = 0; store.onStrings = { notified += 1 }
        let strings = ["News.Digest.Title": "Your digest", "News.Digest.Count_other": "%d stories"]
        XCTAssertTrue(try fixture.install(store, revision: 10, files: files, manifest: fixture.manifest(revision: 10, files: files, strings: strings)).stringsChanged)
        XCTAssertEqual(notified, 1); XCTAssertEqual(store.string("News.Digest.Title"), "Your digest"); XCTAssertNil(store.string("Chat.Info.Title"))
        XCTAssertEqual(fixture.store().string("News.Digest.Count_other"), "%d stories")
        XCTAssertFalse(try fixture.install(store, revision: 11, files: files, manifest: fixture.manifest(revision: 11, files: files, strings: strings)).stringsChanged)
        XCTAssertTrue(try fixture.install(store, revision: 12, files: [:]).stringsChanged); XCTAssertNil(store.string("News.Digest.Title"))
    }

    func testOfficialSkinsValidatePersistReportRevertAndEnforceManifestMembers() throws {
        let store = fixture.store(); var notified = 0; store.onSkins = { notified += 1 }
        let good = Data("{\"manifest\":{\"id\":\"desktop\"}}".utf8), bad = Data("{\"manifest\":{\"id\":\"flat\"}}".utf8), sig = Data(repeating: 7, count: 64)
        let refused = try fixture.install(store, revision: 10, files: [:], skins: ["desktop": (good, sig)])
        XCTAssertEqual(refused.skins, []); XCTAssertEqual(refused.rejected["skin desktop"], "this app takes no skins from updates"); XCTAssertNil(store.skin(id: "desktop"))

        var checked: [String] = []
        store.validateSkin = { id, data, s in checked.append(id); return data == bad ? "needs Row" : (s == sig ? nil : "bad signature") }
        var obj = try JSONSerialization.jsonObject(with: fixture.manifest(revision: 11, files: [:])) as! [String: Any]
        obj["skins"] = [["id": "desktop", "sha256": LoomUpdateFormat.sha256(good), "size": good.count]]
        for members in [[("manifest.json", json(obj)), ("skins/desktop.tgskin", good)],
                        [("manifest.json", json(obj)), ("skins/desktop.tgskin", Data("other".utf8)), ("skins/desktop.tgskin.sig", sig)],
                        [("manifest.json", json(obj)), ("skins/desktop.tgskin", good), ("skins/desktop.tgskin.sig", sig), ("skins/../x.tgskin", good)],
                        [("manifest.json", fixture.manifest(revision: 11, files: [:])), ("skins/desktop.tgskin", good), ("skins/desktop.tgskin.sig", sig)]] {
            let a = zip(members); XCTAssertThrowsError(try store.install(archive: a, update: try fixture.update(a, revision: 11)))
        }
        let inst = try fixture.install(store, revision: 11, files: ["chat.info": try changedScreen], skins: ["desktop": (good, sig), "flat": (bad, sig)])
        XCTAssertEqual(checked, ["desktop", "flat"]); XCTAssertEqual(inst.skins, ["desktop"]); XCTAssertTrue(inst.skinsChanged)
        XCTAssertEqual(inst.rejected["skin flat"], "needs Row"); XCTAssertEqual(inst.accepted, ["chat.info"])
        XCTAssertEqual(store.skin(id: "desktop")?.data, good); XCTAssertEqual(store.skin(id: "desktop")?.signature, sig); XCTAssertNil(store.skin(id: "flat")); XCTAssertEqual(notified, 1)

        let relaunched = fixture.store()
        XCTAssertEqual(relaunched.skinIDs, ["desktop"]); XCTAssertEqual(relaunched.skin(id: "desktop")?.data, good)
        relaunched.reportSkin(id: "desktop", problem: "does not compile"); XCTAssertNil(relaunched.skin(id: "desktop"))
        XCTAssertTrue(try fixture.install(store, revision: 12, files: [:]).skinsChanged); XCTAssertEqual(store.skinIDs, [])
    }

    func testCrashGuardDiskTamperAndCleanup() throws {
        let fm = FileManager.default
        for path in ["beta/283599/5", "stable/283500/3", "beta/283600/.staging-old"] {
            try fm.createDirectory(at: fixture.directory.appendingPathComponent(path, isDirectory: true), withIntermediateDirectories: true)
        }
        let store = fixture.store()
        XCTAssertFalse(fm.fileExists(atPath: fixture.directory.appendingPathComponent("beta/283599").path))
        XCTAssertFalse(fm.fileExists(atPath: fixture.directory.appendingPathComponent("stable").path))
        store.guardSeconds = 60
        try fixture.install(store, revision: 10, files: ["chat.info": try changedScreen, "chat.row": try changedScreen])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: fixture.directory.appendingPathComponent("beta/283600").path).sorted(), ["10", "active.json"])

        let opening = fixture.directory.appendingPathComponent("beta/283600/opening.json")
        XCTAssertNotNil(store.binary(id: "chat.info")); XCTAssertTrue(fm.fileExists(atPath: opening.path))
        let relaunched = fixture.store()
        XCTAssertEqual(relaunched.servedScreens, ["chat.row"])
        XCTAssertEqual(relaunched.status.rejected["chat.info"], "the app quit while it was opening")
        XCTAssertTrue(fixture.problems.contains { $0.contains("chat.info falls back to the app's screen: the app quit while it was opening") })
        XCTAssertFalse(fm.fileExists(atPath: opening.path)); XCTAssertEqual(fixture.store().servedScreens, ["chat.row"])

        relaunched.guardSeconds = 60; XCTAssertNotNil(relaunched.binary(id: "chat.row"))
        relaunched.disarmAll(); XCTAssertFalse(fm.fileExists(atPath: opening.path)); XCTAssertEqual(fixture.store().servedScreens, ["chat.row"])
        relaunched.guardSeconds = 0.05; XCTAssertNotNil(relaunched.binary(id: "chat.row"))
        let cleared = expectation(description: "guard cleared")
        DispatchQueue.global().async { for _ in 0..<200 where fm.fileExists(atPath: opening.path) { Thread.sleep(forTimeInterval: 0.01) }; cleared.fulfill() }
        wait(for: [cleared], timeout: 5)
        XCTAssertFalse(fm.fileExists(atPath: opening.path)); XCTAssertEqual(fixture.store().servedScreens, ["chat.row"])

        let folder = fixture.directory.appendingPathComponent("beta/283600/10", isDirectory: true)
        try Data("swapped".utf8).write(to: folder.appendingPathComponent("screens/chat.row.loomb"))
        fixture.changes = []
        XCTAssertNil(relaunched.binary(id: "chat.row")); XCTAssertEqual(fixture.changes, [["chat.row"]])
        var zipped = try Data(contentsOf: folder.appendingPathComponent("archive.zip")); zipped[40] ^= 1
        try zipped.write(to: folder.appendingPathComponent("archive.zip"))
        let afterTamper = fixture.store()
        XCTAssertEqual(afterTamper.installedRevision, 0); XCTAssertNil(afterTamper.binary(id: "chat.row"))
    }

    func testCleanupKeepsARevisionThatIsBeingInstalled() throws {
        let screen = try changedScreen, store = fixture.store()
        let stop = DispatchSemaphore(value: 0), stopped = expectation(description: "cleanup stopped")
        DispatchQueue.global().async {
            while stop.wait(timeout: .now()) == .timedOut { store.removeOtherBuilds() }
            stopped.fulfill()
        }
        defer { stop.signal() }
        for revision in Int64(1) ... 40 {
            try fixture.install(store, revision: revision, files: ["chat.row": screen])
            XCTAssertEqual(store.binary(id: "chat.row"), screen, "revision \(revision)")
        }
        stop.signal()
        wait(for: [stopped], timeout: 5)
        XCTAssertEqual(fixture.store().installedRevision, 40)
    }

    func testSlowActivationNonBlockingReadsAndDowngradeGuards() throws {
        let screen = try changedScreen
        try fixture.install(fixture.store(), revision: 10, files: ["chat.info": screen])
        let unactivated = LoomUpdateStore(configuration: fixture.configuration(), verify: fixture.verify)
        XCTAssertThrowsError(try fixture.install(unactivated, revision: 9, files: ["chat.row": screen]))
        XCTAssertEqual(unactivated.installedRevision, 10); XCTAssertEqual(unactivated.servedScreens, ["chat.info"])

        let store = LoomUpdateStore(configuration: fixture.configuration(), verify: fixture.verify)
        var changes: [Set<String>] = []; store.onChange = { changes.append($0) }
        let channel = FakeChannel(), older = fixture.archive(revision: 9, files: ["chat.row": screen])
        channel.archives[77] = older; channel.index = try fixture.index([try fixture.entry(older, revision: 9)])
        let updater = LoomUpdater(store: store, channel: channel), gate = DispatchSemaphore(value: 0), queue = DispatchQueue(label: "slow")
        queue.async { gate.wait() }; store.activate(on: queue)

        XCTAssertNil(store.binary(id: "chat.info"))
        let started = ProcessInfo.processInfo.systemUptime
        XCTAssertNil(store.binary(id: "chat.info")); XCTAssertNil(store.servedHash(id: "chat.info"))
        XCTAssertEqual(store.servedHashes, [:]); XCTAssertEqual(store.installedRevision, 0)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 0.25)
        XCTAssertThrowsError(try store.install(archive: older, update: try fixture.update(older, revision: 9)))
        guard case .unavailable? = checked(updater) else { return XCTFail() }
        XCTAssertTrue(channel.downloads.isEmpty)

        gate.signal(); queue.sync {}
        XCTAssertEqual(changes, [["chat.info"]]); XCTAssertEqual(store.installedRevision, 10); XCTAssertEqual(store.binary(id: "chat.info"), screen)
        XCTAssertEqual(checked(updater), .current(10)); XCTAssertTrue(channel.downloads.isEmpty)
        try fixture.install(store, revision: 11, files: ["chat.row": screen])
        XCTAssertEqual(store.installedRevision, 11); XCTAssertEqual(store.servedScreens, ["chat.row"])
    }

    func testWholeNumbersRejectBooleansFractionsAndText() throws {
        func integer(_ literal: String) throws -> Int64 {
            try LoomUpdateFormat.integer(LoomUpdateFormat.object(Data("{\"value\":\(literal)}".utf8), limit: 64), "value")
        }
        for (literal, expected) in [("0", 0), ("1", 1), ("7.0", 7), ("127", 127), ("5000000000", 5_000_000_000)] as [(String, Int64)] {
            XCTAssertEqual(try integer(literal), expected, literal)
        }
        for literal in ["true", "false", "-1", "1.5", "\"1\"", "null"] {
            XCTAssertThrowsError(try integer(literal), literal)
        }
    }

    func testIndexSignatureUpdaterMatchingFlavourIsolationAndSequences() throws {
        let screen = try changedScreen, archive = fixture.archive(revision: 10, files: ["chat.info": screen])
        let doc = try fixture.index([try fixture.entry(archive, revision: 10)]), key = Data(base64Encoded: fixture.publicKey)!
        XCTAssertEqual(try LoomUpdateIndex.parse(doc, publicKey: key, verify: fixture.verify).build(flavour: "beta", appBuild: "283600")?.update?.revision, 10)
        XCTAssertThrowsError(try LoomUpdateIndex.parse(try fixture.index([try fixture.entry(archive, revision: 10)], signer: UpdateSigner()), publicKey: key, verify: fixture.verify))
        var edited = doc; edited[20] = UInt8(ascii: " ")
        XCTAssertThrowsError(try LoomUpdateIndex.parse(edited, publicKey: key, verify: fixture.verify))
        XCTAssertThrowsError(try LoomUpdateIndex.parse(doc.prefix(doc.count - 5), publicKey: key, verify: fixture.verify))

        let store = fixture.store(), channel = FakeChannel(), updater = LoomUpdater(store: store, channel: channel)
        let stableArchive = fixture.archive(revision: 20, files: ["chat.info": screen], manifest: fixture.manifest(revision: 20, files: ["chat.info": screen], flavour: "stable"))
        channel.archives[90] = stableArchive
        let stableEntry = try fixture.entry(stableArchive, revision: 20, flavour: "stable", message: 90)
        let stableIndex = try fixture.index([stableEntry], flavour: "stable")
        channel.post("loom-index-stable.json", caption: "#loomindex_stable", data: stableIndex)
        guard case .unavailable = checked(updater) else { return XCTFail() }
        XCTAssertEqual(channel.queries, ["#loomindex_beta", ""]); XCTAssertTrue(channel.downloads.isEmpty)

        channel.index = stableIndex; guard case let .failed(r1)? = checked(updater), r1.contains("stable's, not beta's") else { return XCTFail() }
        channel.index = try fixture.index([stableEntry]); guard case let .failed(r2)? = checked(updater), r2.contains("lists a stable build") else { return XCTFail() }
        channel.index = try fixture.index([stableEntry], flavour: nil); guard case .failed = checked(updater) else { return XCTFail() }
        channel.index = try fixture.index([try fixture.entry(stableArchive, revision: 20, flavour: "beta", message: 90)]); guard case .failed = checked(updater) else { return XCTFail() }
        channel.index = try fixture.index([try fixture.entry(archive, revision: 10, abi: String(repeating: "c", count: 64))]); XCTAssertEqual(checked(updater), .current(0))
        channel.index = try fixture.index([["flavour": "beta", "appBuild": "283599", "abi": abi], try fixture.entry(archive, revision: 10)]); guard case .failed = checked(updater) else { return XCTFail() }

        channel.posts.removeAll(); channel.downloads = []; channel.indexDownloads = []
        channel.post("loom-index.json", caption: "Legacy", data: try fixture.index([try fixture.entry(archive, revision: 10)], flavour: nil))
        guard case .unavailable = checked(updater) else { return XCTFail() }
        channel.post("loom-index-beta.json", caption: "#loomindex_beta", data: doc, size: LoomUpdateFormat.maxIndex + 1)
        guard case .unavailable = checked(updater) else { return XCTFail() }
        XCTAssertTrue(channel.downloads.isEmpty); XCTAssertEqual(store.installedRevision, 0)

        let msg10 = channel.post("loom-beta-r10.zip", caption: "#loom_beta", data: archive)
        channel.post("loom-index-beta.json", caption: "#loomindex_beta", data: try fixture.index([try fixture.entry(archive, revision: 10, message: msg10)], sequence: 10))
        let second = fixture.archive(revision: 11, files: ["chat.info": screen, "chat.row": screen])
        let msg11 = channel.post("loom-beta-r11.zip", caption: "#loom_beta", data: second)
        let newest = channel.post("loom-index-beta.json", caption: "#loomindex_beta", data: try fixture.index([["flavour": "beta", "appBuild": "283599", "abi": abi], try fixture.entry(second, revision: 11, message: msg11)], sequence: 50))
        channel.unsearchable = [newest]
        channel.post("loom-index-stable.json", caption: "#loomindex_stable", data: stableIndex)
        channel.post("notes.txt", caption: "unrelated", data: Data("hello".utf8))
        channel.queries = []
        guard case let .installed(inst)? = checked(updater) else { return XCTFail() }
        XCTAssertEqual(inst.revision, 11); XCTAssertEqual(channel.queries, ["#loomindex_beta", ""])
        XCTAssertEqual(channel.indexDownloads.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: channel.indexDownloads[0].deletingLastPathComponent().path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: channel.downloads[0].deletingLastPathComponent().path))
        XCTAssertEqual(store.servedHash(id: "chat.info"), LoomUpdateFormat.sha256(screen)); XCTAssertEqual(store.activeRevision, 11)

        channel.queries = []; channel.searchFindsTags = false
        XCTAssertEqual(checked(updater), .current(11)); XCTAssertEqual(channel.queries, ["#loomindex_beta", ""])
        let rev12 = fixture.archive(revision: 12, files: ["chat.row": screen])
        channel.archives[78] = rev12; channel.posts.removeAll()
        channel.index = try fixture.index([try fixture.entry(rev12, revision: 12, message: 78)], sequence: 49)
        guard case let .failed(older)? = checked(updater), older.contains("older") else { return XCTFail() }
        XCTAssertEqual(fixture.store().installedRevision, 11)
        for i in 0 ..< LoomUpdateFormat.recentDocumentsLimit { channel.post("filler-\(i).zip", caption: "f", data: Data("x".utf8)) }
        guard case .unavailable = checked(updater) else { return XCTFail() }
        let stableStore = fixture.store(fixture.configuration(flavour: "stable"))
        XCTAssertNil(stableStore.binary(id: "chat.info")); XCTAssertEqual(stableStore.installedRevision, 0)

        let sourcesArchive = try fixture.sourcesArchive(), stableBase = try fixture.baselineEntry(sourcesArchive, flavour: "stable")
        let sCh = FakeChannel(); sCh.archives[88] = sourcesArchive
        sCh.post("loom-index-stable.json", caption: "#loomindex_stable", data: try fixture.index([stableBase], flavour: "stable"))
        guard case .failure(.channelUnavailable)? = fetched(makeSources(sCh)) else { return XCTFail() }
        sCh.index = try fixture.index([stableBase], flavour: "stable")
        guard case .failure(.invalid)? = fetched(makeSources(sCh)) else { return XCTFail() }
    }

    func testObserversCallbackReleasesWatchdogsAndDeallocationCleanup() throws {
        var clockReads = 0
        let obsUpdater = LoomUpdater(store: fixture.store(), channel: FakeChannel(), now: { clockReads += 1; return Date(timeIntervalSince1970: 1) })
        _ = checked(obsUpdater); for _ in 0..<4 { obsUpdater.start() }
        NotificationCenter.default.post(name: Notification.Name("Platform.didBecomeActive"), object: nil)
        XCTAssertEqual(checked(obsUpdater), .unavailable("no index")); XCTAssertEqual(clockReads, 3)

        let idxDone = expectation(description: "idx"), idxRel = expectation(description: "idxR"), idxStart = expectation(description: "idxS")
        let idxStop = expectation(description: "idxStop"), idxCancelRel = expectation(description: "idxCR"), chansRel = expectation(description: "chans")
        chansRel.expectedFulfillmentCount = 2
        func runIndex(stalled: Bool, release: XCTestExpectation) -> () -> Void {
            let ch = FakeChannel()
            ch.holdUpdate = { [p = Probe(chansRel)] _ in withExtendedLifetime(p) {}; XCTFail(); return {} }
            if stalled { ch.holdSearch = { idxStart.fulfill(); return { idxStop.fulfill() } } }
            return ch.fetchIndex(flavour: "beta") { [p = Probe(release)] data in XCTAssertFalse(stalled); XCTAssertNil(data); withExtendedLifetime(p) { idxDone.fulfill() } }
        }
        let completedIdx = runIndex(stalled: false, release: idxRel), cancelIdx = runIndex(stalled: true, release: idxCancelRel)
        wait(for: [idxDone, idxStart], timeout: 2); cancelIdx(); cancelIdx()
        withExtendedLifetime((completedIdx, cancelIdx)) { wait(for: [idxStop, idxRel, idxCancelRel, chansRel], timeout: 2) }

        let srcCh = FakeChannel(), sources = makeSources(srcCh)
        let srcDone = expectation(description: "src"), srcRel = expectation(description: "srcR"), srcStart = expectation(description: "srcS")
        let srcStop = expectation(description: "srcStop"), srcCancelRel = expectation(description: "srcCR")
        let srcHandle = sources.fetch(progress: { _ in }, completion: { [p = Probe(srcRel)] r in
            guard case .failure(.channelUnavailable) = r else { return XCTFail() }; withExtendedLifetime(p) { srcDone.fulfill() }
        })
        wait(for: [srcDone], timeout: 2)
        srcCh.holdSearch = { srcStart.fulfill(); return { srcStop.fulfill() } }
        let srcCancel = sources.fetch(progress: { [p = Probe(srcCancelRel)] _ in withExtendedLifetime(p) {} }, completion: { _ in XCTFail() })
        wait(for: [srcStart], timeout: 2); srcCancel(); srcCancel()
        withExtendedLifetime((srcHandle, srcCancel)) { wait(for: [srcRel, srcStop, srcCancelRel], timeout: 2) }

        let wdStop = expectation(description: "wdStop"); srcCh.holdSearch = { { wdStop.fulfill() } }; sources.watchdog = 0.5
        XCTAssertEqual(failure(of: sources), .downloadFailed); wait(for: [wdStop], timeout: 2)
        srcCh.holdSearch = nil; XCTAssertEqual(failure(of: sources), .channelUnavailable)

        let upd = LoomUpdater(store: fixture.store(), channel: FakeChannel()), called = expectation(description: "called"), updRel = expectation(description: "updRel")
        upd.check { [p = Probe(updRel)] o in XCTAssertEqual(o, .unavailable("no index")); withExtendedLifetime(p) { called.fulfill() } }
        withExtendedLifetime(upd) { wait(for: [called, updRel], timeout: 2, enforceOrder: true) }

        let archive = fixture.archive(revision: 10, files: ["chat.info": try changedScreen])
        let wdCh = FakeChannel(); wdCh.index = try fixture.index([try fixture.entry(archive, revision: 10)])
        let wdCancel = expectation(description: "wdC"), timedOut = expectation(description: "to")
        wdCh.holdUpdate = { _ in { wdCancel.fulfill() } }
        let timed = LoomUpdater(store: fixture.store(), channel: wdCh); timed.watchdog = 0.5
        timed.check { XCTAssertEqual($0, .failed("timed out")); timedOut.fulfill() }
        XCTAssertEqual(checked(timed), .busy); wait(for: [wdCancel, timedOut], timeout: 3)
        wdCh.index = nil; XCTAssertEqual(checked(timed), .unavailable("no index"))

        let dropCh = FakeChannel(); dropCh.index = try fixture.index([try fixture.entry(archive, revision: 10)])
        let dlStart = expectation(description: "dlS"), dlCancel = expectation(description: "dlC"); var late: ((URL?) -> Void)?
        dropCh.holdUpdate = { c in late = c; dlStart.fulfill(); return { dlCancel.fulfill() } }
        var dropped: LoomUpdater? = LoomUpdater(store: fixture.store(), channel: dropCh)
        dropped?.check { _ in XCTFail() }; wait(for: [dlStart], timeout: 2); dropped = nil; wait(for: [dlCancel], timeout: 2)
        let lateURL = fixture.root.appendingPathComponent("late.zip"); try archive.write(to: lateURL); try XCTUnwrap(late)(lateURL)
        let deadline = Date().addingTimeInterval(2)
        while FileManager.default.fileExists(atPath: lateURL.path), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: lateURL.path))
    }

    private func createTestSymbolicLink(at link: URL, to target: URL, directory: Bool) throws {
        #if os(Windows)
        func winPath(_ url: URL) -> String {
            var path = url.path
            if path.hasPrefix("/"), path.count >= 3, path[path.index(path.startIndex, offsetBy: 2)] == ":" {
                path.removeFirst()
            }
            return path.replacingOccurrences(of: "/", with: "\\")
        }
        let flags = DWORD(SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE) | (directory ? DWORD(SYMBOLIC_LINK_FLAG_DIRECTORY) : 0)
        let failure: DWORD? = winPath(link).withCString(encodedAs: UTF16.self) { name in
            winPath(target).withCString(encodedAs: UTF16.self) { destination in
                CreateSymbolicLinkW(name, destination, flags) == 0 ? GetLastError() : nil
            }
        }
        if let failure {
            if failure == DWORD(ERROR_PRIVILEGE_NOT_HELD) {
                throw XCTSkip("Creating symbolic links requires a privilege on this Windows host")
            }
            throw NSError(domain: "NSWin32ErrorDomain", code: Int(failure), userInfo: nil)
        }
        #else
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #endif
    }

    func testCatalogCoverageAndRegularFileDigests() throws {
        let screens = (0..<128).map { LoomBaselineSources.UpdatedScreen(id: "chat.\(1000 + $0)", source: fixture.root, sha256: "digest\($0)") }
        let served = Dictionary(uniqueKeysWithValues: screens.map { ($0.id, $0.sha256) })
        var catalog = LoomBaselineSources.Catalog(commit: "", screens: [])
        XCTAssertTrue(catalog.covers(served: [:])); XCTAssertFalse(catalog.covers(served: served))
        catalog.revision = LoomBaselineSources.Revision(revision: 1, commit: "", screens: screens)
        XCTAssertTrue(catalog.covers(served: [:])); XCTAssertTrue(catalog.covers(served: served))
        XCTAssertTrue(catalog.covers(served: ["chat.1127": "digest127"])); XCTAssertTrue(catalog.covers(served: served.filter { $0.key.hasSuffix("3") }))
        var wrong = served; wrong["chat.1127"] = "digest126"; XCTAssertFalse(catalog.covers(served: wrong))
        wrong["chat.1127"] = nil; wrong["chat.extra"] = "digest127"; XCTAssertFalse(catalog.covers(served: wrong))
        wrong["chat.1127"] = "digest127"; XCTAssertFalse(catalog.covers(served: wrong))

        let file = fixture.root.appendingPathComponent("screen.loom"), body = Data("example".utf8)
        try body.write(to: file)
        let path = file.standardizedFileURL.path, hash = LoomUpdateFormat.sha256(body)
        var plain = LoomBaselineSources.Catalog(commit: "", screens: [], digests: [path: hash])
        XCTAssertEqual(plain.verifiedData(file), body)
        plain.revision = LoomBaselineSources.Revision(revision: 1, commit: "", screens: [], digests: [path: "changed"])
        XCTAssertNil(plain.verifiedData(file))
        XCTAssertNil(plain.digest(of: fixture.root.appendingPathComponent("absent")))
    }

    func testCatalogSymlinkDigests() throws {
        let file = fixture.root.appendingPathComponent("screen.loom"), link = fixture.root.appendingPathComponent("alias.loom"), body = Data("example".utf8)
        try body.write(to: file); try createTestSymbolicLink(at: link, to: file, directory: false)
        let direct = link.standardizedFileURL.path, res = file.resolvingSymlinksInPath().standardizedFileURL.path, hash = LoomUpdateFormat.sha256(body)
        var sym = LoomBaselineSources.Catalog(commit: "", screens: [], digests: [res: hash])
        XCTAssertEqual(sym.verifiedData(link), body)
        sym.revision = LoomBaselineSources.Revision(revision: 1, commit: "", screens: [], digests: [res: "changed"]); XCTAssertNil(sym.verifiedData(link))
        sym.digests[direct] = hash; XCTAssertEqual(sym.verifiedData(link), body)
        sym.revision?.digests[direct] = "changed"; XCTAssertNil(sym.verifiedData(link))
        XCTAssertNil(sym.digest(of: fixture.root.appendingPathComponent("absent")))
    }

    func testSharedDirectoryIndexing() throws {
        let dir = fixture.root.appendingPathComponent("Source files + cache", isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("beta/283600", isDirectory: true), withIntermediateDirectories: true)
        try checkSharedDirectoryIndexing(dir)
    }

    func testSharedSymlinkDirectoryIndexing() throws {
        let dir = fixture.root.appendingPathComponent("Source files + cache", isDirectory: true), alias = fixture.root.appendingPathComponent("Alias", isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("beta/283600", isDirectory: true), withIntermediateDirectories: true)
        try createTestSymbolicLink(at: alias, to: dir, directory: true)
        try checkSharedDirectoryIndexing(alias)
    }

    private func checkSharedDirectoryIndexing(_ directory: URL) throws {
        let archive = try fixture.sourcesArchive()
        let baseline = LoomUpdateIndex.Baseline(message: 88, size: archive.count, sha256: LoomUpdateFormat.sha256(archive), signature: fixture.key.signature(for: archive))
        let sources = LoomBaselineSources(configuration: fixture.configuration(), directory: directory, channel: FakeChannel(), verify: fixture.verify)
        let installed = try sources.install(archive: archive, baseline: baseline), reloaded = try sources.loadCached()
        XCTAssertEqual(installed, reloaded)
        let folder = directory.appendingPathComponent("beta/283600/sources/packages/ChatUI/Sources/ChatUI/Loom", isDirectory: true)
        var expected: [String: String] = [:]
        for name in ["chat.info.loom", "chat.info.mock.json", "chat.row.loom", "components.loom"] {
            let url = folder.appendingPathComponent(name), r = url.resolvingSymlinksInPath(), data = try Data(contentsOf: url), digest = LoomUpdateFormat.sha256(data)
            expected[url.standardizedFileURL.path] = digest; expected[r.standardizedFileURL.path] = digest
            XCTAssertEqual(reloaded.verifiedData(url), data); XCTAssertEqual(reloaded.verifiedData(r), data)
        }
        XCTAssertEqual(reloaded.digests, expected)
    }

    func testSourceCancellationSkipsQueuedWorkSuppressesDeliveryAndStopsAtEachStep() throws {
        let archive = try fixture.sourcesArchive()
        let baseline = LoomUpdateIndex.Baseline(message: 88, size: archive.count, sha256: LoomUpdateFormat.sha256(archive), signature: fixture.key.signature(for: archive))
        var verifications = 0
        let queued = LoomBaselineSources(configuration: fixture.configuration(), directory: fixture.directory, channel: FakeChannel(),
                                         verify: { [v = fixture.verify] d, s, k in verifications += 1; return v(d, s, k) }, deliver: { $0() })
        _ = try queued.install(archive: archive, baseline: baseline)
        let drained = expectation(description: "drained")
        queued.cached { initial in
            XCTAssertNotNil(initial); let prev = verifications
            for _ in 0..<3 { queued.sources(served: [:]) { _ in XCTFail() }() }
            _ = queued.sources(served: [:]) { r in guard case .success = r else { return XCTFail() }; XCTAssertEqual(verifications - prev, 1); drained.fulfill() }
        }
        wait(for: [drained], timeout: 5)

        for shouldCancel in [false, true] {
            let ready = expectation(description: "queued"); ready.expectedFulfillmentCount = 2; var pending: [() -> Void] = [], replies = 0
            let s = LoomBaselineSources(configuration: fixture.configuration(), directory: fixture.directory, channel: FakeChannel(), verify: fixture.verify, deliver: { pending.append($0); ready.fulfill() })
            let cancel = s.fetch(progress: { _ in XCTFail() }, completion: { r in guard case .failure(.channelUnavailable) = r else { return XCTFail() }; replies += 1 })
            wait(for: [ready], timeout: 5); if shouldCancel { cancel(); cancel() }; pending.forEach { $0() }; XCTAssertEqual(replies, shouldCancel ? 0 : 1)
        }
        let cacheReady = expectation(description: "cache"); var pendingCache: (() -> Void)?, cacheReplies = 0
        let cacheSources = LoomBaselineSources(configuration: fixture.configuration(), directory: fixture.directory, channel: FakeChannel(), verify: fixture.verify, deliver: { pendingCache = $0; cacheReady.fulfill() })
        let cancelCache = cacheSources.sources(served: [:]) { _ in cacheReplies += 1 }
        wait(for: [cacheReady], timeout: 5); cancelCache(); try XCTUnwrap(pendingCache)(); XCTAssertEqual(cacheReplies, 0)

        for stop in [LoomBaselineSources.Step.index, .download, .verify] {
            let ch = FakeChannel(); ch.index = try fixture.index([try fixture.baselineEntry(archive)]); ch.archives[88] = archive
            let s = makeSources(ch, dir: fixture.root.appendingPathComponent("step-\(stop)", isDirectory: true)), done = expectation(description: "stop \(stop)")
            s.cached { _ in
                var cancel: (() -> Void)?
                cancel = s.fetch(progress: { step in
                    guard step == stop else { return }; cancel?()
                    s.cached { XCTAssertNil($0); if stop == .index { XCTAssertTrue(ch.queries.isEmpty) }; XCTAssertEqual(ch.downloads.count, stop == .verify ? 1 : 0); done.fulfill() }
                }, completion: { _ in XCTFail() })
            }
            wait(for: [done], timeout: 5)
        }
    }

    func testSignedBaselineAndRevisionSourcesTamperRejectionAndArchiveSlices() throws {
        let screen = try changedScreen, updateArchive = fixture.archive(revision: 10, files: ["chat.info": screen])
        let baselineArchive = try fixture.sourcesArchive(), revisionArchive = try fixture.sourcesArchive(kind: "revision", revision: 10, files: ["chat.info": screen])
        let store = fixture.store(), ch = FakeChannel(), updater = LoomUpdater(store: store, channel: ch)
        ch.archives[77] = updateArchive; ch.archives[88] = baselineArchive; ch.archives[89] = revisionArchive
        ch.index = try fixture.index([try fixture.entry(updateArchive, revision: 10, baseline: baselineArchive, sources: revisionArchive)])
        guard case .installed = checked(updater) else { return XCTFail() }
        let served = store.servedHashes; XCTAssertEqual(served, ["chat.info": LoomUpdateFormat.sha256(screen)])

        let sources = makeSources(ch), manager = FileManager.default, stale = ["stable", "beta/283599"]
        for root in [sources.directory, fixture.directory] {
            for path in stale { try manager.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true) }
        }
        guard case let .success(catalog)? = resolved(sources, served: served) else { return XCTFail() }
        for path in stale {
            XCTAssertFalse(manager.fileExists(atPath: sources.directory.appendingPathComponent(path).path))
            XCTAssertTrue(manager.fileExists(atPath: fixture.directory.appendingPathComponent(path).path))
        }
        XCTAssertEqual(catalog.revision?.revision, 10); XCTAssertEqual(catalog.revision?.commit, "fedcba9876543210")
        let found = catalog.sources(served: served)
        XCTAssertEqual(found.keys.sorted(), ["chat.info", "chat.row"])
        XCTAssertEqual(try String(contentsOf: found["chat.info"]!, encoding: .utf8), Fixture.revisedSource)
        XCTAssertEqual(try String(contentsOf: found["chat.row"]!, encoding: .utf8), Fixture.screen)
        XCTAssertEqual(catalog.verifiedData(found["chat.info"]!), Data(Fixture.revisedSource.utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: found["chat.info"]!.deletingLastPathComponent().appendingPathComponent("components.loom").path))
        XCTAssertTrue(catalog.covers(served: served))
        XCTAssertEqual(catalog.sources(served: [:])["chat.info"].map { try? String(contentsOf: $0, encoding: .utf8) }, Fixture.screen)
        XCTAssertNil(catalog.sources(served: ["chat.info": String(repeating: "e", count: 64)])["chat.info"])
        let downloads = ch.downloads.count; ch.queries = []
        guard case .success(catalog)? = resolved(makeSources(ch), served: served) else { return XCTFail() }
        XCTAssertEqual(ch.queries, []); XCTAssertEqual(ch.downloads.count, downloads)
        guard case let .success(again)? = fetched(makeSources(ch)) else { return XCTFail() }
        XCTAssertEqual(again, catalog); XCTAssertEqual(ch.downloads.count, downloads)

        for (name, arch, signer) in [("key", revisionArchive, UpdateSigner() as UpdateSigner?),
                                     ("rev", try fixture.sourcesArchive(kind: "revision", revision: 9, files: ["chat.info": screen]), nil),
                                     ("flavour", try fixture.sourcesArchive(kind: "revision", revision: 10, flavour: "stable", files: ["chat.info": screen]), nil),
                                     ("baseline", baselineArchive, nil)] {
            let fch = FakeChannel(); fch.archives[88] = baselineArchive; fch.archives[89] = arch
            fch.index = try fixture.index([try fixture.entry(updateArchive, revision: 10, baseline: baselineArchive, sources: arch, sourcesSigner: signer)])
            guard case let .success(cat)? = resolved(makeSources(fch, dir: fixture.root.appendingPathComponent("S-\(name)", isDirectory: true)), served: served) else { return XCTFail(name) }
            XCTAssertNil(cat.revision, name); XCTAssertNil(cat.sources(served: served)["chat.info"], name); XCTAssertNotNil(cat.sources(served: served)["chat.row"], name)
        }

        let badRow = try fixture.sourcesArchive(rowSHA: String(repeating: "d", count: 64)), ech = FakeChannel()
        let esrc = makeSources(ech, dir: fixture.root.appendingPathComponent("EditorSources", isDirectory: true))
        XCTAssertNil(cached(esrc)); XCTAssertEqual(failure(of: esrc), .channelUnavailable)
        ech.index = try fixture.index([["flavour": "beta", "appBuild": "283600", "abi": abi]]); XCTAssertEqual(failure(of: esrc), .notPublished)
        ech.index = try fixture.index([try fixture.baselineEntry(badRow, abi: String(repeating: "c", count: 64))]); XCTAssertEqual(failure(of: esrc), .notPublished)
        ech.index = try fixture.index([try fixture.baselineEntry(badRow)]); XCTAssertEqual(failure(of: esrc), .downloadFailed)
        ech.archives[88] = badRow; ech.index = try fixture.index([try fixture.baselineEntry(badRow, signer: UpdateSigner())])
        guard case .failure(.invalid)? = fetched(esrc) else { return XCTFail() }
        let foreign = try fixture.sourcesArchive(appBuild: "283601"); ech.archives[88] = foreign; ech.index = try fixture.index([try fixture.baselineEntry(foreign)])
        guard case .failure(.invalid)? = fetched(esrc) else { return XCTFail() }
        XCTAssertNil(cached(esrc))

        ech.archives[88] = badRow; ech.index = try fixture.index([["flavour": "beta", "appBuild": "283599", "abi": abi], try fixture.baselineEntry(badRow)])
        guard case let .success(ecat)? = fetched(esrc) else { return XCTFail() }
        XCTAssertEqual(ecat.commit, "0123456789abcdef"); XCTAssertEqual(ecat.screens.map(\.id), ["chat.info", "chat.row"]); XCTAssertEqual(ecat.screens.map(\.matchesBuild), [true, false])
        let info = ecat.screens[0], folder = info.source.deletingLastPathComponent(), fm = FileManager.default
        XCTAssertEqual(try String(contentsOf: info.source, encoding: .utf8), Fixture.screen); XCTAssertEqual(info.binary.lastPathComponent, "chat.info.loomb")
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("chat.info.mock.json").path))
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("components.loom").path))
        XCTAssertFalse(fm.fileExists(atPath: folder.appendingPathComponent("chat.info.test.loom").path))
        XCTAssertFalse(fm.fileExists(atPath: esrc.directory.appendingPathComponent("beta/283600/sources/packages/LoomTelegram").path))
        XCTAssertFalse(fm.fileExists(atPath: ech.downloads[0].deletingLastPathComponent().path))
        XCTAssertEqual(ecat.verifiedData(info.source), Data(Fixture.screen.utf8)); XCTAssertNotNil(ecat.verifiedData(folder.appendingPathComponent("components.loom")))
        try Data("Text(\"swapped\")".utf8).write(to: info.source)
        XCTAssertNil(ecat.verifiedData(info.source)); XCTAssertNil(ecat.verifiedData(folder.appendingPathComponent("nothing.loom")))
        ech.index = nil; XCTAssertEqual(cached(makeSources(ech, dir: esrc.directory)), ecat)
        let kept = esrc.directory.appendingPathComponent("beta/283600/archive.zip")
        var tampered = try Data(contentsOf: kept); tampered[tampered.count / 2] ^= 0xff; try tampered.write(to: kept)
        XCTAssertNil(cached(makeSources(ech, dir: esrc.directory)))

        let m = Data("{}".utf8), raw = Data(repeating: 42, count: 8192); var z = zip([("manifest.json", m), ("chat.row.loomb", raw)])
        let comment = Data("archive comment".utf8); z[z.endIndex - 2] = UInt8(comment.count); z.append(comment)
        let slice = (Data(repeating: 0, count: 51) + z + Data(repeating: 0, count: 17))[51 ..< (51 + z.count)]
        XCTAssertEqual(try LoomUpdateArchive.names(slice), ["manifest.json", "chat.row.loomb"])
        XCTAssertEqual(try LoomUpdateArchive.files(slice, only: ["manifest.json"]), ["manifest.json": m])
        let unpacked = try LoomUpdateArchive.files(slice); XCTAssertEqual(unpacked["chat.row.loomb"], raw); XCTAssertEqual(unpacked["chat.row.loomb"]?.startIndex, 0)
        XCTAssertNoThrow(try LoomUpdateArchive.names(zip([("manifest.json", m), ("sources/packages/A/Sources/A/Loom/a.loom", Data())]), kind: .sources))
        for name in ["sources/../a.loom", "sources/packages//a.loom", "sources/.hidden/a.loom", "sources/a\\b.loom", "a.loomb", "sources/a b.loom"] {
            XCTAssertThrowsError(try LoomUpdateArchive.names(zip([("manifest.json", m), (name, Data())]), kind: .sources), name)
        }
        XCTAssertThrowsError(try LoomUpdateArchive.names(zip([("manifest.json", m), ("sources/packages/A/Sources/A/Loom/a.loom", Data())])))
    }
}
