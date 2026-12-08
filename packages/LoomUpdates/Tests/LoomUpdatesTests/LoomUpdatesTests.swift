import CryptoKit
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomUpdates
import XCTest

private let abi = String(repeating: "a", count: 64)

private func compile(_ source: String) throws -> Data {
    try LoomCompiler.compile(source, trust: .app).encoded()
}

private func json(_ value: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
}

private func zip(_ entries: [(String, Data)]) -> Data {
    var body = Data()
    var directory = Data()
    func short(_ value: Int, _ data: inout Data) { data.append(contentsOf: [UInt8(value & 0xff), UInt8((value >> 8) & 0xff)]) }
    func word(_ value: Int, _ data: inout Data) { for shift in [0, 8, 16, 24] { data.append(UInt8((value >> shift) & 0xff)) } }
    for (name, data) in entries {
        let nameBytes = Data(name.utf8)
        let offset = body.count
        word(0x0403_4b50, &body); short(20, &body); short(0, &body); short(0, &body); short(0, &body); short(0x21, &body)
        word(0, &body); word(data.count, &body); word(data.count, &body); short(nameBytes.count, &body); short(0, &body)
        body.append(nameBytes)
        body.append(data)
        word(0x0201_4b50, &directory); short(0x0314, &directory); short(20, &directory); short(0, &directory); short(0, &directory)
        short(0, &directory); short(0x21, &directory); word(0, &directory); word(data.count, &directory); word(data.count, &directory)
        short(nameBytes.count, &directory); short(0, &directory); short(0, &directory); short(0, &directory); short(0, &directory)
        word(0, &directory); word(offset, &directory)
        directory.append(nameBytes)
    }
    var out = body
    out.append(directory)
    word(0x0605_4b50, &out); short(0, &out); short(0, &out); short(entries.count, &out); short(entries.count, &out)
    word(directory.count, &out); word(body.count, &out); short(0, &out)
    return out
}

@available(macOS 10.15, *)
private final class Fixture {
    let root: URL
    let key = Curve25519.Signing.PrivateKey()
    var publicKey: String { key.publicKey.rawRepresentation.base64EncodedString() }
    let bundles: URL
    let directory: URL
    var problems: [String] = []
    var changes: [Set<String>] = []

    static let screen = """
    state title = ""
    state count = 0
    VStack { Text(title) }
    """

    static let revisedSource = """
    state title = ""
    state count = 0
    state extra = 1
    VStack { Text(title); Text("new") }
    """

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-updates-\(UUID().uuidString)", isDirectory: true)
        bundles = root.appendingPathComponent("Resources", isDirectory: true)
        directory = root.appendingPathComponent("Telegram Loom Updates", isDirectory: true)
        try bundled("ChatUI", "chat.info", try compile(Fixture.screen))
        try bundled("ChatUI", "chat.row", try compile(Fixture.screen))
        try bundled("AuthUI", "auth.phone", try compile(Fixture.screen))
        try bundled("WalletUI", "wallet.send", try compile("meta sensitive = true\n" + Fixture.screen))
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func bundled(_ package: String, _ id: String, _ data: Data) throws {
        let folder = bundles.appendingPathComponent("\(package)_\(package).bundle/Contents/Resources/Loom", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(id + ".loomb"))
    }

    var verify: LoomUpdateStore.Verify {
        { content, signature, key in
            (try? Curve25519.Signing.PublicKey(rawRepresentation: key))?.isValidSignature(signature, for: content) == true
        }
    }

    func configuration(flavour: String = "beta", appBuild: String = "283600", abi: String = abi) -> LoomUpdateStore.Configuration {
        LoomUpdateStore.Configuration(flavour: flavour, appBuild: appBuild, abi: abi, publicKey: publicKey, directory: directory, bundles: bundles)!
    }

    func store(_ configuration: LoomUpdateStore.Configuration? = nil) -> LoomUpdateStore {
        let store = LoomUpdateStore(configuration: configuration ?? self.configuration(), verify: verify)
        store.onProblem = { [weak self] in self?.problems.append($0) }
        store.onChange = { [weak self] in self?.changes.append($0) }
        store.activateNow()
        return store
    }

    func manifest(revision: Int64, files: [String: Data], flavour: String = "beta", appBuild: String = "283600", abi: String = abi) -> Data {
        json([
            "format": "telegram-loom-update-v1", "kind": "update", "flavour": flavour, "appBuild": appBuild, "revision": revision, "abi": abi,
            "revert": files.isEmpty, "commit": "0123456789", "createdAt": "2026-11-29T00:00:00Z",
            "files": files.keys.sorted().map { ["id": $0, "sha256": LoomUpdateFormat.sha256(files[$0]!), "size": files[$0]!.count] },
        ])
    }

    func archive(revision: Int64, files: [String: Data], manifest: Data? = nil) -> Data {
        zip([("manifest.json", manifest ?? self.manifest(revision: revision, files: files))] + files.keys.sorted().map { ($0 + ".loomb", files[$0]!) })
    }

    func update(_ archive: Data, revision: Int64, signer: Curve25519.Signing.PrivateKey? = nil) throws -> LoomUpdateIndex.Update {
        LoomUpdateIndex.Update(revision: revision, message: 77, size: archive.count, sha256: LoomUpdateFormat.sha256(archive),
                               signature: try (signer ?? key).signature(for: archive), revert: false)
    }

    func index(_ builds: [[String: Any]], signer: Curve25519.Signing.PrivateKey? = nil, flavour: String? = "beta", sequence: Int64 = 1) throws -> Data {
        var object: [String: Any] = ["format": "telegram-loom-index-v1", "updatedAt": "2026-11-29T00:00:00Z", "builds": builds]
        if let flavour {
            object["flavour"] = flavour
            object["sequence"] = sequence
        }
        var content = json(object)
        content.append(0x0a)
        let signature = try (signer ?? key).signature(for: content).base64EncodedString()
        return content + Data("<!-- telegram-loom-signature:\nedSignature: \(signature)\nlength: \(content.count)\n-->\n".utf8)
    }

    func entry(_ archive: Data, revision: Int64, abi: String = abi) throws -> [String: Any] {
        ["flavour": "beta", "appBuild": "283600", "abi": abi,
         "update": ["revision": revision, "message": 77, "size": archive.count, "sha256": LoomUpdateFormat.sha256(archive),
                    "signature": try key.signature(for: archive).base64EncodedString(), "revert": false]]
    }
}

private final class FakeChannel: LoomUpdateChannel {
    struct Post {
        let message: Int32
        let name: String
        let caption: String
        let data: Data
        var size: Int?
    }

    var posts: [Post] = []
    var archives: [Int32: Data] = [:]
    var downloads: [URL] = []
    var indexDownloads: [URL] = []
    var queries: [String] = []
    var searchFindsTags = true
    private var next: Int32 = 1000

    var index: Data? {
        get { posts.last { $0.name == "loom-index-beta.json" }?.data }
        set {
            posts.removeAll { $0.name == "loom-index-beta.json" }
            if let newValue {
                post("loom-index-beta.json", caption: "#loomindex_beta Loom index: beta", data: newValue)
            }
        }
    }

    @discardableResult
    func post(_ name: String, caption: String, data: Data, size: Int? = nil) -> Int32 {
        next += 1
        posts.append(Post(message: next, name: name, caption: caption, data: data, size: size))
        return next
    }

    func documents(matching query: String, limit: Int, _ completion: @escaping ([LoomChannelDocument]?) -> Void) -> () -> Void {
        queries.append(query)
        let found = posts.filter { query.isEmpty || (searchFindsTags && $0.caption.contains(query)) }
        let newest = found.sorted { $0.message > $1.message }.prefix(limit)
        completion(newest.map { LoomChannelDocument(message: $0.message, name: $0.name, size: $0.size ?? $0.data.count) })
        return {}
    }

    func fetchArchive(message: Int32, _ completion: @escaping (URL?) -> Void) -> () -> Void {
        guard let data = archives[message] ?? posts.first(where: { $0.message == message })?.data else {
            completion(nil)
            return {}
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tg-update-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("archive.zip")
        try? data.write(to: url)
        if archives[message] != nil || posts.contains(where: { $0.message == message && !$0.name.hasPrefix("loom-index") }) {
            downloads.append(url)
        } else {
            indexDownloads.append(url)
        }
        completion(url)
        return {}
    }
}

@available(macOS 10.15, *)
final class LoomUpdatesTests: XCTestCase {
    private var fixture: Fixture!

    override func setUpWithError() throws {
        fixture = try Fixture()
    }

    override func tearDown() {
        fixture = nil
    }

    private var changedScreen: Data {
        get throws { try compile("state title = \"\"\nstate count = 0\nstate extra = 1\nVStack { Text(title); Text(\"new\") }") }
    }

    func testAnUpdateInstallsServesItsScreensAndSurvivesARelaunch() throws {
        let store = fixture.store()
        XCTAssertNil(store.binary(id: "chat.info"))
        let screen = try changedScreen
        let archive = fixture.archive(revision: 10, files: ["chat.info": screen])
        let installation = try store.install(archive: archive, update: try fixture.update(archive, revision: 10))
        XCTAssertEqual(installation.changed, ["chat.info"])
        XCTAssertEqual(installation.accepted, ["chat.info"])
        XCTAssertEqual(store.binary(id: "chat.info"), screen)
        XCTAssertNil(store.binary(id: "chat.row"))
        XCTAssertEqual(fixture.changes, [["chat.info"]])
        let status = store.status
        XCTAssertEqual(status.revision, 10)
        XCTAssertEqual(status.screenCount, 1)
        XCTAssertTrue(status.rejected.isEmpty)

        let relaunched = fixture.store()
        XCTAssertEqual(relaunched.installedRevision, 10)
        XCTAssertEqual(relaunched.binary(id: "chat.info"), screen)
        XCTAssertNoThrow(try Document(data: relaunched.binary(id: "chat.info")!, limits: .bundled))
    }

    func testSignaturesFromAnotherKeyAndTamperedArchivesAreRejected() throws {
        let store = fixture.store()
        let archive = fixture.archive(revision: 10, files: ["chat.info": try changedScreen])
        let stranger = Curve25519.Signing.PrivateKey()
        XCTAssertThrowsError(try store.install(archive: archive, update: try fixture.update(archive, revision: 10, signer: stranger)))
        var tampered = archive
        tampered[tampered.count - 30] ^= 1
        let honest = try fixture.update(archive, revision: 10)
        XCTAssertThrowsError(try store.install(archive: tampered, update: honest))
        let resigned = LoomUpdateIndex.Update(revision: 10, message: 1, size: tampered.count, sha256: LoomUpdateFormat.sha256(tampered), signature: honest.signature, revert: false)
        XCTAssertThrowsError(try store.install(archive: tampered, update: resigned))
        XCTAssertEqual(store.installedRevision, 0)
        XCTAssertNil(store.binary(id: "chat.info"))
    }

    func testUpdatesForAnotherBuildFlavourOrAbiAreRejected() throws {
        let store = fixture.store()
        let screen = try changedScreen
        for manifest in [fixture.manifest(revision: 10, files: ["chat.info": screen], appBuild: "283599"),
                         fixture.manifest(revision: 10, files: ["chat.info": screen], flavour: "stable"),
                         fixture.manifest(revision: 10, files: ["chat.info": screen], abi: String(repeating: "b", count: 64)),
                         fixture.manifest(revision: 11, files: ["chat.info": screen])] {
            let archive = fixture.archive(revision: 10, files: ["chat.info": screen], manifest: manifest)
            XCTAssertThrowsError(try store.install(archive: archive, update: try fixture.update(archive, revision: 10)))
        }
        XCTAssertEqual(store.installedRevision, 0)
    }

    func testOlderAndRepeatedRevisionsAreRejectedAndARevertGoesBackToTheApp() throws {
        let store = fixture.store()
        let first = fixture.archive(revision: 10, files: ["chat.info": try changedScreen])
        try store.install(archive: first, update: try fixture.update(first, revision: 10))
        XCTAssertThrowsError(try store.install(archive: first, update: try fixture.update(first, revision: 10)))
        let older = fixture.archive(revision: 9, files: ["chat.row": try changedScreen])
        XCTAssertThrowsError(try store.install(archive: older, update: try fixture.update(older, revision: 9)))
        let revert = fixture.archive(revision: 11, files: [:])
        let installation = try store.install(archive: revert, update: try fixture.update(revert, revision: 11))
        XCTAssertEqual(installation.changed, ["chat.info"])
        XCTAssertNil(store.binary(id: "chat.info"))
        XCTAssertEqual(fixture.store().installedRevision, 11)
    }

    func testSizesPathsAndUnexpectedMembersAreRejected() throws {
        let store = fixture.store()
        let screen = try changedScreen
        let archive = fixture.archive(revision: 10, files: ["chat.info": screen])
        let update = try fixture.update(archive, revision: 10)
        let wrongSize = LoomUpdateIndex.Update(revision: 10, message: 1, size: archive.count + 1, sha256: update.sha256, signature: update.signature, revert: false)
        XCTAssertThrowsError(try store.install(archive: archive, update: wrongSize))
        for name in ["../chat.info.loomb", "sub/chat.info.loomb", "notes.txt", ".hidden.loomb", "components.loomb"] {
            let hostile = zip([("manifest.json", fixture.manifest(revision: 10, files: ["chat.info": screen])), ("chat.info.loomb", screen), (name, screen)])
            XCTAssertThrowsError(try store.install(archive: hostile, update: try fixture.update(hostile, revision: 10)), name)
        }
        let doubled = zip([("manifest.json", fixture.manifest(revision: 10, files: ["chat.info": screen])), ("chat.info.loomb", screen), ("chat.info.loomb", screen)])
        XCTAssertThrowsError(try store.install(archive: doubled, update: try fixture.update(doubled, revision: 10)))
        let missing = zip([("manifest.json", fixture.manifest(revision: 10, files: ["chat.info": screen, "chat.row": screen])), ("chat.info.loomb", screen)])
        XCTAssertThrowsError(try store.install(archive: missing, update: try fixture.update(missing, revision: 10)))
        let large = Data(repeating: 1, count: LoomUpdateFormat.maxFile + 1)
        let oversized = fixture.archive(revision: 10, files: ["chat.info": large])
        XCTAssertThrowsError(try store.install(archive: oversized, update: try fixture.update(oversized, revision: 10)))
        XCTAssertEqual(store.installedRevision, 0)
    }

    func testAMemberThatIsNotWhatTheManifestSaysIsRejected() throws {
        let store = fixture.store()
        let screen = try changedScreen
        let manifest = fixture.manifest(revision: 10, files: ["chat.info": screen])
        let swapped = zip([("manifest.json", manifest), ("chat.info.loomb", try compile(Fixture.screen))])
        XCTAssertThrowsError(try store.install(archive: swapped, update: try fixture.update(swapped, revision: 10)))
    }

    func testScreensThatFailValidationFallBackOneByOne() throws {
        let store = fixture.store()
        let screen = try changedScreen
        let files: [String: Data] = [
            "chat.info": screen,
            "chat.row": try compile("state title = \"\"\nVStack { Text(title) }"),
            "auth.phone": screen,
            "wallet.send": try compile("meta sensitive = true\n" + Fixture.screen),
            "new.screen": screen,
            "settings.appupdate": screen,
        ]
        var broken = files
        broken["chat.junk"] = Data("not bytecode".utf8)
        try fixture.bundled("ChatUI", "chat.junk", try compile(Fixture.screen))
        let archive = fixture.archive(revision: 10, files: broken)
        let installation = try store.install(archive: archive, update: try fixture.update(archive, revision: 10))
        XCTAssertEqual(installation.accepted, ["chat.info"])
        XCTAssertEqual(installation.rejected["chat.row"], "missing state: count")
        XCTAssertEqual(installation.rejected["auth.phone"], "protected: always from the app bundle")
        XCTAssertEqual(installation.rejected["settings.appupdate"], "protected: always from the app bundle")
        XCTAssertEqual(installation.rejected["wallet.send"], "sensitive: always from the app bundle")
        XCTAssertEqual(installation.rejected["new.screen"], "not in this build")
        XCTAssertTrue(installation.rejected["chat.junk"]?.hasPrefix("does not decode") == true)
        XCTAssertEqual(store.servedScreens, ["chat.info"])
        XCTAssertEqual(fixture.problems.count, 6)
        XCTAssertEqual(fixture.store().servedScreens, ["chat.info"])
    }

    func testFilesChangedOnDiskAreNotServed() throws {
        let store = fixture.store()
        let archive = fixture.archive(revision: 10, files: ["chat.info": try changedScreen, "chat.row": try changedScreen])
        try store.install(archive: archive, update: try fixture.update(archive, revision: 10))
        let folder = fixture.directory.appendingPathComponent("beta/283600/10", isDirectory: true)
        try Data("swapped".utf8).write(to: folder.appendingPathComponent("screens/chat.info.loomb"))
        fixture.changes = []
        XCTAssertNil(store.binary(id: "chat.info"))
        XCTAssertEqual(fixture.changes, [["chat.info"]])
        XCTAssertNotNil(store.binary(id: "chat.row"))

        var zipped = try Data(contentsOf: folder.appendingPathComponent("archive.zip"))
        zipped[40] ^= 1
        try zipped.write(to: folder.appendingPathComponent("archive.zip"))
        let relaunched = fixture.store()
        XCTAssertEqual(relaunched.installedRevision, 0)
        XCTAssertNil(relaunched.binary(id: "chat.row"))
    }

    func testScreensLoadedBeforeASlowActivationReloadWhenItFinishes() throws {
        let screen = try changedScreen
        let archive = fixture.archive(revision: 10, files: ["chat.info": screen])
        try fixture.store().install(archive: archive, update: try fixture.update(archive, revision: 10))
        let store = LoomUpdateStore(configuration: fixture.configuration(), verify: fixture.verify)
        var changes: [Set<String>] = []
        store.onChange = { changes.append($0) }
        let gate = DispatchSemaphore(value: 0)
        let queue = DispatchQueue(label: "slow activation")
        queue.async { gate.wait() }
        store.activate(on: queue)
        XCTAssertNil(store.binary(id: "chat.info"))
        gate.signal()
        queue.sync {}
        XCTAssertEqual(changes, [["chat.info"]])
        XCTAssertEqual(store.binary(id: "chat.info"), screen)
    }

    func testOnlyTheFirstReadWaitsForASlowActivation() throws {
        let screen = try changedScreen
        let archive = fixture.archive(revision: 10, files: ["chat.info": screen])
        try fixture.store().install(archive: archive, update: try fixture.update(archive, revision: 10))
        let store = LoomUpdateStore(configuration: fixture.configuration(), verify: fixture.verify)
        var changes: [Set<String>] = []
        store.onChange = { changes.append($0) }
        let gate = DispatchSemaphore(value: 0)
        let queue = DispatchQueue(label: "slow activation")
        queue.async { gate.wait() }
        store.activate(on: queue)
        XCTAssertNil(store.binary(id: "chat.info"))
        let started = ProcessInfo.processInfo.systemUptime
        XCTAssertNil(store.binary(id: "chat.info"))
        XCTAssertNil(store.servedHash(id: "chat.info"))
        XCTAssertEqual(store.servedHashes, [:])
        XCTAssertEqual(store.installedRevision, 0)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 0.25)
        gate.signal()
        queue.sync {}
        XCTAssertEqual(changes, [["chat.info"]])
        XCTAssertEqual(store.binary(id: "chat.info"), screen)
    }

    func testActivationCleansOnlyTheCurrentBuild() throws {
        let manager = FileManager.default
        for path in ["beta/283599/5", "stable/283500/3", "beta/283600/.staging-old"] {
            try manager.createDirectory(at: fixture.directory.appendingPathComponent(path, isDirectory: true), withIntermediateDirectories: true)
        }
        _ = fixture.store()
        XCTAssertTrue(manager.fileExists(atPath: fixture.directory.appendingPathComponent("beta/283599").path))
        XCTAssertTrue(manager.fileExists(atPath: fixture.directory.appendingPathComponent("stable").path))
        let store = fixture.store()
        let archive = fixture.archive(revision: 10, files: ["chat.info": try changedScreen])
        try store.install(archive: archive, update: try fixture.update(archive, revision: 10))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: fixture.directory.appendingPathComponent("beta/283600").path).sorted(), ["10", "active.json"])
    }

    func testTheIndexMustBeSignedByTheUpdateKey() throws {
        let archive = fixture.archive(revision: 10, files: ["chat.info": try changedScreen])
        let document = try fixture.index([try fixture.entry(archive, revision: 10)])
        let key = Data(base64Encoded: fixture.publicKey)!
        let index = try LoomUpdateIndex.parse(document, publicKey: key, verify: fixture.verify)
        XCTAssertEqual(index.build(flavour: "beta", appBuild: "283600")?.update?.revision, 10)
        let forged = try fixture.index([try fixture.entry(archive, revision: 10)], signer: Curve25519.Signing.PrivateKey())
        XCTAssertThrowsError(try LoomUpdateIndex.parse(forged, publicKey: key, verify: fixture.verify))
        var edited = document
        edited[20] = UInt8(ascii: " ")
        XCTAssertThrowsError(try LoomUpdateIndex.parse(edited, publicKey: key, verify: fixture.verify))
        XCTAssertThrowsError(try LoomUpdateIndex.parse(document.prefix(document.count - 5), publicKey: key, verify: fixture.verify))
    }

    func testTheUpdaterInstallsTheNewestRevisionForItsBuildFromTheChannel() throws {
        let store = fixture.store()
        let channel = FakeChannel()
        let updater = LoomUpdater(store: store, channel: channel)
        let screen = try changedScreen
        let archive = fixture.archive(revision: 10, files: ["chat.info": screen])
        channel.archives[77] = archive
        channel.index = try fixture.index([
            ["flavour": "beta", "appBuild": "283599", "abi": abi],
            try fixture.entry(archive, revision: 10),
        ])
        XCTAssertEqual(checked(updater), .installed(LoomUpdateStore.Installation(revision: 10, changed: ["chat.info"], accepted: ["chat.info"], rejected: [:])))
        XCTAssertEqual(store.binary(id: "chat.info"), screen)
        XCTAssertFalse(FileManager.default.fileExists(atPath: channel.downloads[0].deletingLastPathComponent().path))
        XCTAssertEqual(checked(updater), .current(10))
        XCTAssertEqual(channel.downloads.count, 1)
    }

    func testStableAndBetaFilesInOneChannelNeverCross() throws {
        let store = fixture.store()
        let channel = FakeChannel()
        let updater = LoomUpdater(store: store, channel: channel)
        let screen = try changedScreen
        let stableArchive = fixture.archive(revision: 20, files: ["chat.info": screen],
                                            manifest: fixture.manifest(revision: 20, files: ["chat.info": screen], flavour: "stable"))
        channel.archives[90] = stableArchive
        var stableEntry = try fixture.entry(stableArchive, revision: 20)
        stableEntry["flavour"] = "stable"
        var stableUpdate = stableEntry["update"] as! [String: Any]
        stableUpdate["message"] = 90
        stableEntry["update"] = stableUpdate
        let stableIndex = try fixture.index([stableEntry], flavour: "stable")
        channel.post("loom-index-stable.json", caption: "#loomindex_stable Loom index: stable", data: stableIndex)
        guard case .unavailable = checked(updater) else { return XCTFail("beta has no index yet; stable's is not read") }
        XCTAssertEqual(channel.queries, ["#loomindex_beta", ""])
        XCTAssertTrue(channel.downloads.isEmpty)

        channel.index = stableIndex
        guard case let .failed(reason)? = checked(updater) else { return XCTFail("stable's index posted under beta's name must be refused") }
        XCTAssertTrue(reason.contains("stable's, not beta's"), reason)
        channel.index = try fixture.index([stableEntry])
        guard case let .failed(stray)? = checked(updater) else { return XCTFail("a beta index that lists a stable build must be refused") }
        XCTAssertTrue(stray.contains("lists a stable build"), stray)
        channel.index = try fixture.index([stableEntry], flavour: nil)
        guard case .failed = checked(updater) else { return XCTFail("an index without a flavour is not beta's") }
        XCTAssertTrue(channel.downloads.isEmpty)

        var mislabelled = stableEntry
        mislabelled["flavour"] = "beta"
        channel.index = try fixture.index([mislabelled])
        guard case .failed = checked(updater) else { return XCTFail("a stable archive listed as beta must be refused by its signed manifest") }
        XCTAssertEqual(store.installedRevision, 0)
        XCTAssertNil(store.binary(id: "chat.info"))

        let betaArchive = fixture.archive(revision: 10, files: ["chat.info": screen])
        channel.archives[77] = betaArchive
        channel.index = try fixture.index([try fixture.entry(betaArchive, revision: 10)], sequence: 2)
        channel.post("loom-index-stable.json", caption: "#loomindex_stable Loom index: stable", data: stableIndex)
        channel.post("loom-index.json", caption: "Loom index for builds before per-flavour indexes", data: try fixture.index([stableEntry], flavour: nil))
        XCTAssertEqual(checked(updater), .installed(LoomUpdateStore.Installation(revision: 10, changed: ["chat.info"], accepted: ["chat.info"], rejected: [:])))
        XCTAssertEqual(store.servedHash(id: "chat.info"), LoomUpdateFormat.sha256(screen))
        XCTAssertEqual(store.activeRevision, 10)

        let stableStore = fixture.store(fixture.configuration(flavour: "stable"))
        stableStore.activateNow()
        XCTAssertNil(stableStore.binary(id: "chat.info"), "beta's installed revision is not served to stable")
        XCTAssertEqual(stableStore.installedRevision, 0)

        let sourcesArchive = try sourcesArchive()
        var stableBaseline = try baselineEntry(sourcesArchive)
        stableBaseline["flavour"] = "stable"
        channel.archives[88] = sourcesArchive
        channel.index = nil
        channel.post("loom-index-stable.json", caption: "#loomindex_stable Loom index: stable", data: try fixture.index([stableBaseline], flavour: "stable"))
        guard case .failure(.channelUnavailable)? = fetched(makeSources(channel)) else { return XCTFail("stable's index is not beta's") }
        channel.index = try fixture.index([stableBaseline], flavour: "stable")
        guard case .failure(.invalid)? = fetched(makeSources(channel)) else { return XCTFail("stable sources are not beta's") }
    }

    func testTheUpdaterReadsItsFlavoursNewestIndexWhateverIsPostedAfterIt() throws {
        let store = fixture.store()
        let channel = FakeChannel()
        let updater = LoomUpdater(store: store, channel: channel)
        let first = fixture.archive(revision: 10, files: ["chat.info": try changedScreen])
        let second = fixture.archive(revision: 11, files: ["chat.info": try changedScreen, "chat.row": try changedScreen])
        var firstEntry = try fixture.entry(first, revision: 10)
        var firstUpdate = firstEntry["update"] as! [String: Any]
        firstUpdate["message"] = Int(channel.post("loom-beta-283600-r10.zip", caption: "#loom_beta Loom beta 283600 r10", data: first))
        firstEntry["update"] = firstUpdate
        channel.post("loom-index-beta.json", caption: "#loomindex_beta Loom index: beta 283600 r10", data: try fixture.index([firstEntry], sequence: 10))
        var secondEntry = try fixture.entry(second, revision: 11)
        var secondUpdate = secondEntry["update"] as! [String: Any]
        secondUpdate["message"] = Int(channel.post("loom-beta-283600-r11.zip", caption: "#loom_beta Loom beta 283600 r11", data: second))
        secondEntry["update"] = secondUpdate
        channel.post("loom-index-beta.json", caption: "#loomindex_beta Loom index: beta 283600 r11", data: try fixture.index([secondEntry], sequence: 11))
        channel.post("loom-stable-283600-r12.zip", caption: "#loom_stable Loom stable 283600 r12", data: Data("zip".utf8))
        channel.post("loom-index-stable.json", caption: "#loomindex_stable Loom index: stable", data: try fixture.index([], flavour: "stable", sequence: 12))
        channel.post("notes.txt", caption: "an unrelated post", data: Data("hello".utf8))
        guard case let .installed(installation)? = checked(updater) else { return XCTFail("the newest beta index must be found") }
        XCTAssertEqual(installation.revision, 11)
        XCTAssertEqual(channel.queries, ["#loomindex_beta"])
        XCTAssertEqual(channel.indexDownloads.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: channel.indexDownloads[0].deletingLastPathComponent().path))

        channel.queries = []
        channel.searchFindsTags = false
        XCTAssertEqual(checked(updater), .current(11))
        XCTAssertEqual(channel.queries, ["#loomindex_beta", ""], "without a tag match the recent files are read")

        for index in 0 ..< LoomUpdateFormat.recentDocumentsLimit {
            channel.post("filler-\(index).zip", caption: "filler", data: Data("x".utf8))
        }
        guard case .unavailable = checked(updater) else { return XCTFail("an index outside every bounded lookup is quietly missing") }
        XCTAssertEqual(store.installedRevision, 11)
    }

    func testAStaleOversizedOrLegacyIndexIsNotUsed() throws {
        let store = fixture.store()
        let channel = FakeChannel()
        let updater = LoomUpdater(store: store, channel: channel)
        let archive = fixture.archive(revision: 10, files: ["chat.info": try changedScreen])
        channel.archives[77] = archive
        channel.post("loom-index.json", caption: "Loom index for builds before per-flavour indexes", data: try fixture.index([try fixture.entry(archive, revision: 10)], flavour: nil))
        guard case .unavailable = checked(updater) else { return XCTFail("the combined index for older builds is not read") }

        channel.post("loom-index-beta.json", caption: "#loomindex_beta Loom index", data: try fixture.index([try fixture.entry(archive, revision: 10)]), size: LoomUpdateFormat.maxIndex + 1)
        guard case .unavailable = checked(updater) else { return XCTFail("an index over the size limit is not downloaded") }
        XCTAssertTrue(channel.downloads.isEmpty)

        channel.index = try fixture.index([try fixture.entry(archive, revision: 10)], sequence: 50)
        guard case .installed = checked(updater) else { return XCTFail("the current index installs") }
        channel.index = try fixture.index([try fixture.entry(archive, revision: 10)], sequence: 50)
        XCTAssertEqual(checked(updater), .current(10))
        let newer = fixture.archive(revision: 12, files: ["chat.row": try changedScreen])
        var entry = try fixture.entry(newer, revision: 12)
        var update = entry["update"] as! [String: Any]
        update["message"] = 78
        entry["update"] = update
        channel.archives[78] = newer
        channel.index = try fixture.index([entry], sequence: 49)
        guard case let .failed(reason)? = checked(updater) else { return XCTFail("an index older than one already read must be refused") }
        XCTAssertTrue(reason.contains("older"), reason)
        XCTAssertEqual(fixture.store().installedRevision, 10)
        XCTAssertEqual(store.servedScreens, ["chat.info"])
    }

    func testChannelReplacedScreensGetTheirRevisionsSignedSources() throws {
        let store = fixture.store()
        let channel = FakeChannel()
        let updater = LoomUpdater(store: store, channel: channel)
        let screen = try changedScreen
        let updateArchive = fixture.archive(revision: 10, files: ["chat.info": screen])
        let baselineArchive = try sourcesArchive()
        let revisionArchive = revisionSourcesArchive(revision: 10, files: ["chat.info": screen])
        channel.archives[77] = updateArchive
        channel.archives[88] = baselineArchive
        channel.archives[89] = revisionArchive
        channel.index = try fixture.index([try entry(update: updateArchive, revision: 10, baseline: baselineArchive, sources: revisionArchive)])
        guard case .installed = checked(updater) else { return XCTFail("the update installs") }
        let served = store.servedHashes
        XCTAssertEqual(served, ["chat.info": LoomUpdateFormat.sha256(screen)])

        let sources = makeSources(channel)
        guard case let .success(catalog)? = resolved(sources, served: served) else { return XCTFail("the sources load") }
        XCTAssertEqual(catalog.revision?.revision, 10)
        XCTAssertEqual(catalog.revision?.commit, "fedcba9876543210")
        let found = catalog.sources(served: served)
        XCTAssertEqual(found.keys.sorted(), ["chat.info", "chat.row"])
        XCTAssertEqual(try String(contentsOf: found["chat.info"]!, encoding: .utf8), Fixture.revisedSource)
        XCTAssertEqual(try String(contentsOf: found["chat.row"]!, encoding: .utf8), Fixture.screen)
        XCTAssertEqual(catalog.verifiedData(found["chat.info"]!), Data(Fixture.revisedSource.utf8), "a channel-replaced screen's source is checked against its revision archive")
        XCTAssertTrue(FileManager.default.fileExists(atPath: found["chat.info"]!.deletingLastPathComponent().appendingPathComponent("components.loom").path))
        XCTAssertTrue(catalog.covers(served: served))
        XCTAssertEqual(catalog.sources(served: [:])["chat.info"].map { try? String(contentsOf: $0, encoding: .utf8) }, Fixture.screen, "the bundle's own screen keeps the build's source")
        XCTAssertNil(catalog.sources(served: ["chat.info": String(repeating: "e", count: 64)])["chat.info"], "a screen served from another revision has no source")

        let relaunched = makeSources(FakeChannel())
        let revision = try XCTUnwrap(relaunched.verifiedSource(id: "chat.info", servedHash: served["chat.info"]))
        let build = try XCTUnwrap(relaunched.verifiedSource(id: "chat.row", servedHash: nil))
        XCTAssertNil(relaunched.verifiedSource(id: "chat.info", servedHash: "unknown"))
        let updatedModule = revision.url.deletingLastPathComponent().appendingPathComponent("components.loom")
        let updated = try Data(contentsOf: updatedModule)
        XCTAssertEqual(String(decoding: updated, as: UTF8.self), "component Updated() { Text(\"revision\") }")
        XCTAssertNoThrow(try revision.validate(updatedModule, updated))
        XCTAssertThrowsError(try build.validate(updatedModule, updated))
        XCTAssertThrowsError(try revision.validate(updatedModule, Data("changed".utf8)))

        let downloads = channel.downloads.count
        channel.queries = []
        guard case .success(catalog)? = resolved(makeSources(channel), served: served) else { return XCTFail("kept sources load") }
        XCTAssertEqual(channel.queries, [], "kept sources that cover the served screens need no channel")
        XCTAssertEqual(channel.downloads.count, downloads)
        guard case let .success(again)? = fetched(makeSources(channel)) else { return XCTFail("a fresh fetch loads") }
        XCTAssertEqual(again, catalog)
        XCTAssertEqual(channel.downloads.count, downloads, "kept archives with the index's signatures are not downloaded again")
    }

    func testRevisionSourcesThatAreForgedOrMislabelledAreNotUsed() throws {
        let screen = try changedScreen
        let baselineArchive = try sourcesArchive()
        let served = ["chat.info": LoomUpdateFormat.sha256(screen)]
        let updateArchive = fixture.archive(revision: 10, files: ["chat.info": screen])
        let cases: [(String, Data, Curve25519.Signing.PrivateKey?)] = [
            ("another key", revisionSourcesArchive(revision: 10, files: ["chat.info": screen]), Curve25519.Signing.PrivateKey()),
            ("another revision", revisionSourcesArchive(revision: 9, files: ["chat.info": screen]), nil),
            ("another flavour", revisionSourcesArchive(revision: 10, files: ["chat.info": screen], flavour: "stable"), nil),
            ("a baseline", try sourcesArchive(), nil),
        ]
        for (name, archive, signer) in cases {
            let channel = FakeChannel()
            channel.archives[88] = baselineArchive
            channel.archives[89] = archive
            channel.index = try fixture.index([try entry(update: updateArchive, revision: 10, baseline: baselineArchive, sources: archive, signer: signer)])
            let sources = LoomBaselineSources(configuration: fixture.configuration(), directory: fixture.root.appendingPathComponent("Sources \(name)", isDirectory: true),
                                              channel: channel, verify: fixture.verify, deliver: { $0() })
            guard case let .success(catalog)? = resolved(sources, served: served) else { return XCTFail("the baseline still loads: \(name)") }
            XCTAssertNil(catalog.revision, name)
            XCTAssertNil(catalog.sources(served: served)["chat.info"], name)
            XCTAssertNotNil(catalog.sources(served: served)["chat.row"], name)
        }
    }

    func testTheUpdaterSkipsUpdatesForAnotherAbiAndFailedDownloads() throws {
        let store = fixture.store()
        let channel = FakeChannel()
        let updater = LoomUpdater(store: store, channel: channel)
        let archive = fixture.archive(revision: 10, files: ["chat.info": try changedScreen])
        channel.archives[77] = archive
        channel.index = try fixture.index([try fixture.entry(archive, revision: 10, abi: String(repeating: "c", count: 64))])
        XCTAssertEqual(checked(updater), .current(0))
        channel.index = try fixture.index([try fixture.entry(archive, revision: 10)])
        channel.archives = [:]
        guard case .failed = checked(updater) else { return XCTFail("a missing archive must fail the check") }
        channel.index = nil
        guard case .unavailable = checked(updater) else { return XCTFail("a missing index means no update") }
        XCTAssertEqual(store.installedRevision, 0)
    }

    func testAnArchivePackedByTheCIScriptInstalls() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = repository.appendingPathComponent("buildbox/loom-publish.py")
        guard FileManager.default.fileExists(atPath: script.path), FileManager.default.fileExists(atPath: "/usr/bin/python3") else {
            throw XCTSkip("needs the repository's buildbox/loom-publish.py and python3")
        }
        let work = fixture.root.appendingPathComponent("python", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let screen = try changedScreen
        let row = try compile("state title = \"\"\nstate count = 0\nVStack { Text(title); Text(\"row\"); Text(\"more\"); Text(\"padding to compress padding to compress\") }")
        try screen.write(to: work.appendingPathComponent("chat.info.loomb"))
        try row.write(to: work.appendingPathComponent("chat.row.loomb"))
        try fixture.manifest(revision: 12, files: ["chat.info": screen, "chat.row": row]).write(to: work.appendingPathComponent("manifest.json"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", script.path, "pack", "--manifest", work.appendingPathComponent("manifest.json").path, "--output", work.appendingPathComponent("update.zip").path,
                             work.appendingPathComponent("chat.info.loomb").path, work.appendingPathComponent("chat.row.loomb").path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let archive = try Data(contentsOf: work.appendingPathComponent("update.zip"))
        XCTAssertEqual(try LoomUpdateArchive.names(archive), ["manifest.json", "chat.info.loomb", "chat.row.loomb"])
        let store = fixture.store()
        let installation = try store.install(archive: archive, update: try fixture.update(archive, revision: 12))
        XCTAssertEqual(installation.accepted, ["chat.info", "chat.row"])
        XCTAssertEqual(store.binary(id: "chat.row"), row)
    }

    func testArchiveOffsetsAreRelativeToTheProvidedDataSlice() throws {
        let manifest = Data("{}".utf8)
        let screen = Data(repeating: 42, count: 8192)
        var archive = zip([("manifest.json", manifest), ("chat.row.loomb", screen)])
        let comment = Data("archive comment".utf8)
        archive[archive.endIndex - 2] = UInt8(comment.count)
        archive.append(comment)
        var envelope = Data(repeating: 0, count: 51)
        envelope.append(archive)
        envelope.append(Data(repeating: 0, count: 17))
        let slice = envelope[51 ..< (51 + archive.count)]
        XCTAssertEqual(try LoomUpdateArchive.names(slice), ["manifest.json", "chat.row.loomb"])
        XCTAssertEqual(try LoomUpdateArchive.files(slice, only: ["manifest.json"]), ["manifest.json": manifest])
        let files = try LoomUpdateArchive.files(slice)
        XCTAssertEqual(files["chat.row.loomb"], screen)
        XCTAssertEqual(files["chat.row.loomb"]?.startIndex, 0)
    }

    func testActivatingAFullSizeUpdateStaysCheap() throws {
        var files: [String: Data] = [:]
        let filler = String((0 ..< 5000).map { Character(UnicodeScalar(UInt8(97 + $0 % 26))) })
        for index in 0 ..< 400 {
            let id = "chat.bulk\(index)"
            try fixture.bundled("ChatUI", id, try compile(Fixture.screen))
            files[id] = try compile("state title = \"\"\nstate count = 0\nVStack { Text(\"\(index) \(filler)\") }")
        }
        let store = fixture.store()
        let archive = fixture.archive(revision: 10, files: files)
        let installation = try store.install(archive: archive, update: try fixture.update(archive, revision: 10))
        XCTAssertEqual(installation.accepted.count, 400)
        let started = Date()
        let relaunched = fixture.store()
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(relaunched.installedRevision, 10)
        print("loom-updates: activating a \(archive.count / 1024) KB update with \(files.count) screens took \(Int(elapsed * 1000)) ms")
        XCTAssertLessThan(elapsed, 2)
    }

    private func checked(_ updater: LoomUpdater) -> LoomUpdater.Outcome? {
        let done = expectation(description: "check")
        var outcome: LoomUpdater.Outcome?
        updater.check { value in
            outcome = value
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return outcome
    }

    private func sourcesArchive(flavour: String = "beta", appBuild: String = "283600", rowSHA: String? = nil) throws -> Data {
        let bundled = fixture.bundles.appendingPathComponent("ChatUI_ChatUI.bundle/Contents/Resources/Loom", isDirectory: true)
        let info = try Data(contentsOf: bundled.appendingPathComponent("chat.info.loomb"))
        let row = try Data(contentsOf: bundled.appendingPathComponent("chat.row.loomb"))
        let folder = "sources/packages/ChatUI/Sources/ChatUI/Loom/"
        let manifest = json([
            "format": "telegram-loom-sources-v1", "kind": "baseline", "flavour": flavour, "appBuild": appBuild, "revision": 0, "abi": abi,
            "commit": "0123456789abcdef", "createdAt": "2026-11-30T00:00:00Z",
            "files": [
                ["id": "chat.info", "sha256": LoomUpdateFormat.sha256(info), "size": info.count],
                ["id": "chat.row", "sha256": rowSHA ?? LoomUpdateFormat.sha256(row), "size": row.count],
            ],
            "sources": ["packages/ChatUI/Sources/ChatUI/Loom/chat.info.loom", "packages/ChatUI/Sources/ChatUI/Loom/chat.row.loom"],
        ])
        return zip([
            ("manifest.json", manifest),
            (folder + "chat.info.loom", Data(Fixture.screen.utf8)),
            (folder + "chat.info.mock.json", Data("{}".utf8)),
            (folder + "chat.info.test.loom", Data("test \"x\" { }".utf8)),
            (folder + "chat.row.loom", Data(Fixture.screen.utf8)),
            (folder + "components.loom", Data("component Row() { Text(\"\") }".utf8)),
            ("sources/packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom", Data("component X() { Text(\"\") }".utf8)),
        ])
    }

    private func baselineEntry(_ archive: Data, signer: Curve25519.Signing.PrivateKey? = nil) throws -> [String: Any] {
        ["flavour": "beta", "appBuild": "283600", "abi": abi,
         "baseline": ["message": 88, "size": archive.count, "sha256": LoomUpdateFormat.sha256(archive),
                      "signature": try (signer ?? fixture.key).signature(for: archive).base64EncodedString(), "commit": "0123456789", "screens": 2]]
    }

    private func revisionSourcesArchive(revision: Int64, files: [String: Data], flavour: String = "beta") -> Data {
        let folder = "sources/packages/ChatUI/Sources/ChatUI/Loom/"
        let manifest = json([
            "format": "telegram-loom-sources-v1", "kind": "revision", "flavour": flavour, "appBuild": "283600", "revision": revision, "abi": abi,
            "commit": "fedcba9876543210", "createdAt": "2026-12-01T00:00:00Z",
            "files": files.keys.sorted().map { ["id": $0, "sha256": LoomUpdateFormat.sha256(files[$0]!), "size": files[$0]!.count] },
            "sources": ["packages/ChatUI/Sources/ChatUI/Loom/chat.info.loom", "packages/ChatUI/Sources/ChatUI/Loom/chat.row.loom"],
        ])
        return zip([
            ("manifest.json", manifest),
            (folder + "chat.info.loom", Data(Fixture.revisedSource.utf8)),
            (folder + "chat.row.loom", Data(Fixture.screen.utf8)),
            (folder + "components.loom", Data("component Updated() { Text(\"revision\") }".utf8)),
        ])
    }

    private func entry(update: Data, revision: Int64, baseline: Data, sources: Data, signer: Curve25519.Signing.PrivateKey? = nil) throws -> [String: Any] {
        var entry = try fixture.entry(update, revision: revision)
        var listed = entry["update"] as! [String: Any]
        listed["sources"] = ["revision": revision, "message": 89, "size": sources.count, "sha256": LoomUpdateFormat.sha256(sources),
                             "signature": try (signer ?? fixture.key).signature(for: sources).base64EncodedString()]
        entry["update"] = listed
        entry["baseline"] = try baselineEntry(baseline)["baseline"]
        return entry
    }

    private func resolved(_ sources: LoomBaselineSources, served: [String: String]) -> Result<LoomBaselineSources.Catalog, LoomBaselineSources.Failure>? {
        let done = expectation(description: "sources")
        var outcome: Result<LoomBaselineSources.Catalog, LoomBaselineSources.Failure>?
        _ = sources.sources(served: served) { value in
            outcome = value
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return outcome
    }

    private func makeSources(_ channel: FakeChannel) -> LoomBaselineSources {
        LoomBaselineSources(configuration: fixture.configuration(), directory: fixture.root.appendingPathComponent("Telegram Loom Sources", isDirectory: true),
                            channel: channel, verify: fixture.verify, deliver: { $0() })
    }

    private func fetched(_ sources: LoomBaselineSources) -> Result<LoomBaselineSources.Catalog, LoomBaselineSources.Failure>? {
        let done = expectation(description: "fetch")
        var outcome: Result<LoomBaselineSources.Catalog, LoomBaselineSources.Failure>?
        var steps: [LoomBaselineSources.Step] = []
        _ = sources.fetch(progress: { steps.append($0) }, completion: { value in
            outcome = value
            done.fulfill()
        })
        wait(for: [done], timeout: 10)
        if case .success = outcome { XCTAssertEqual(steps.first, .index) }
        return outcome
    }

    private func failure(of sources: LoomBaselineSources) -> LoomBaselineSources.Failure? {
        guard case let .failure(failure)? = fetched(sources) else { return nil }
        return failure
    }

    private func cached(_ sources: LoomBaselineSources) -> LoomBaselineSources.Catalog? {
        let done = expectation(description: "cached")
        var catalog: LoomBaselineSources.Catalog?
        sources.cached { value in
            catalog = value
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return catalog
    }

    func testSourceCachesSurviveOtherFlavoursAndBuildsOffline() throws {
        let root = fixture.root.appendingPathComponent("Telegram Loom Sources")
        var installs: [(LoomBaselineSources, URL)] = []
        for (flavour, build) in [("beta", "283690"), ("stable", "283690"), ("beta", "283692")] {
            let channel = FakeChannel()
            let archive = try sourcesArchive(flavour: flavour, appBuild: build)
            var entry = try baselineEntry(archive)
            entry["flavour"] = flavour
            entry["appBuild"] = build
            channel.archives[88] = archive
            channel.post("loom-index-\(flavour).json", caption: "#loomindex_\(flavour)", data: try fixture.index([entry], flavour: flavour))
            let configuration = fixture.configuration(flavour: flavour, appBuild: build)
            let sources = LoomBaselineSources(configuration: configuration, directory: root, channel: channel, verify: fixture.verify, deliver: { $0() })
            guard case let .success(catalog)? = fetched(sources) else { return XCTFail("missing \(flavour) \(build)") }
            let url = try XCTUnwrap(catalog.sources(served: [:])["chat.info"])
            XCTAssertTrue(url.path.hasPrefix(root.appendingPathComponent("\(flavour)/\(build)").path + "/"))
            installs.append((sources, url))
        }
        for (sources, url) in installs {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            let relaunched = LoomBaselineSources(configuration: sources.configuration, directory: root, channel: FakeChannel(), verify: fixture.verify, deliver: { $0() })
            XCTAssertEqual(cached(relaunched)?.sources(served: [:])["chat.info"], url)
        }
    }

    func testLegacyCacheIsImportedBeforeAnOlderAppRemovesIt() throws {
        let archive = try sourcesArchive()
        let channel = FakeChannel()
        channel.archives[88] = archive
        channel.index = try fixture.index([try baselineEntry(archive)])
        let legacy = makeSources(channel)
        guard case .success? = fetched(legacy) else { return XCTFail("missing legacy sources") }
        let root = fixture.root.appendingPathComponent("Telegram Loom")
        let config = try XCTUnwrap(LoomUpdateStore.Configuration(flavour: "beta", appBuild: "283600", abi: abi, publicKey: fixture.publicKey,
                                                                 directory: root.appendingPathComponent("Telegram Loom Updates"), bundles: fixture.bundles, legacyCacheRoot: fixture.root))
        let url = root.appendingPathComponent("Telegram Loom Sources")
        let offline = LoomBaselineSources(configuration: config, directory: url, channel: FakeChannel(), verify: fixture.verify, deliver: { $0() })
        let loaded = expectation(description: "imported sources")
        var sourceURL: URL?
        offline.cached { catalog in
            sourceURL = catalog?.sources(served: [:])["chat.info"]
            XCTAssertEqual(offline.verifiedSource(id: "chat.info", servedHash: nil)?.url, sourceURL)
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 10)
        let source = try XCTUnwrap(sourceURL)
        try FileManager.default.removeItem(at: legacy.directory)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), Fixture.screen)
    }

    func testTheEditorFetchesThisBuildsSignedSourcesAndMarksScreensThatDifferFromTheBundle() throws {
        let archive = try sourcesArchive(rowSHA: String(repeating: "d", count: 64))
        let channel = FakeChannel()
        channel.archives[88] = archive
        channel.index = try fixture.index([["flavour": "beta", "appBuild": "283599", "abi": abi], try baselineEntry(archive)])
        let sources = makeSources(channel)
        XCTAssertNil(cached(sources))
        let outcome = fetched(sources)
        guard case let .success(catalog)? = outcome else { return XCTFail("the published sources must load: \(String(describing: outcome))") }
        XCTAssertEqual(catalog.commit, "0123456789abcdef")
        XCTAssertEqual(catalog.screens.map(\.id), ["chat.info", "chat.row"])
        XCTAssertEqual(catalog.screens.map(\.matchesBuild), [true, false])
        let info = catalog.screens[0]
        XCTAssertEqual(try String(contentsOf: info.source, encoding: .utf8), Fixture.screen)
        XCTAssertEqual(info.binary.lastPathComponent, "chat.info.loomb")
        let folder = info.source.deletingLastPathComponent()
        let manager = FileManager.default
        XCTAssertTrue(manager.fileExists(atPath: folder.appendingPathComponent("chat.info.mock.json").path))
        XCTAssertTrue(manager.fileExists(atPath: folder.appendingPathComponent("components.loom").path))
        XCTAssertFalse(manager.fileExists(atPath: folder.appendingPathComponent("chat.info.test.loom").path))
        XCTAssertFalse(manager.fileExists(atPath: sources.directory.appendingPathComponent("beta/283600/sources/packages/LoomTelegram").path))
        XCTAssertFalse(manager.fileExists(atPath: channel.downloads[0].deletingLastPathComponent().path))
        XCTAssertEqual(catalog.verifiedData(info.source), Data(Fixture.screen.utf8), "an unpacked source reads back only with the signed archive's bytes")
        XCTAssertNotNil(catalog.verifiedData(folder.appendingPathComponent("components.loom")), "modules next to a screen are covered too")
        try Data("Text(\"swapped\")".utf8).write(to: info.source)
        XCTAssertNil(catalog.verifiedData(info.source), "a source another process changed after unpacking is refused")
        XCTAssertNil(catalog.verifiedData(folder.appendingPathComponent("nothing.loom")))

        channel.index = nil
        XCTAssertEqual(cached(makeSources(channel)), catalog)
        let kept = sources.directory.appendingPathComponent("beta/283600/archive.zip")
        var tampered = try Data(contentsOf: kept)
        tampered[tampered.count / 2] ^= 0xff
        try tampered.write(to: kept)
        XCTAssertNil(cached(makeSources(channel)))
    }

    func testTheEditorSaysWhenTheSourcesAreMissingUnreachableOrNotSigned() throws {
        let archive = try sourcesArchive()
        let channel = FakeChannel()
        let sources = makeSources(channel)
        XCTAssertEqual(failure(of: sources), .channelUnavailable)
        channel.index = try fixture.index([["flavour": "beta", "appBuild": "283600", "abi": abi]])
        XCTAssertEqual(failure(of: sources), .notPublished)
        var otherAbi = try baselineEntry(archive)
        otherAbi["abi"] = String(repeating: "c", count: 64)
        channel.index = try fixture.index([otherAbi])
        XCTAssertEqual(failure(of: sources), .notPublished)
        channel.index = try fixture.index([try baselineEntry(archive)])
        XCTAssertEqual(failure(of: sources), .downloadFailed)
        channel.archives[88] = archive
        channel.index = try fixture.index([try baselineEntry(archive, signer: Curve25519.Signing.PrivateKey())])
        guard case .failure(.invalid)? = fetched(sources) else { return XCTFail("sources signed by another key must be rejected") }
        let foreign = try sourcesArchive(appBuild: "283601")
        channel.archives[88] = foreign
        channel.index = try fixture.index([try baselineEntry(foreign)])
        guard case .failure(.invalid)? = fetched(sources) else { return XCTFail("sources of another build must be rejected") }
        XCTAssertNil(cached(sources))
    }

    func testSourcesArchivesAcceptOnlySafeSourcePaths() throws {
        let manifest = Data("{}".utf8)
        XCTAssertNoThrow(try LoomUpdateArchive.names(zip([("manifest.json", manifest), ("sources/packages/A/Sources/A/Loom/a.loom", Data())]), kind: .sources))
        for name in ["sources/../a.loom", "sources/packages//a.loom", "sources/.hidden/a.loom", "sources/a\\b.loom", "a.loomb", "sources/a b.loom"] {
            XCTAssertThrowsError(try LoomUpdateArchive.names(zip([("manifest.json", manifest), (name, Data())]), kind: .sources), name)
        }
        XCTAssertThrowsError(try LoomUpdateArchive.names(zip([("manifest.json", manifest), ("sources/packages/A/Sources/A/Loom/a.loom", Data())])))
    }
}
