@testable import AppWiring
import ContentDigest
import Foundation
import InputDataUI
import LoomCompiler
import LoomTelegram
import LoomUI
import LoomUpdates
import SwiftSignalKit
@_spi(Testing) import TelegramCore
import XCTest

final class AppScreenUpdatesTests: WiringTestCase {
    private let key = Ed25519.SigningKey(), channel = Posts()
    private var root: URL!
    private var kept: [AppScreenUpdates] = []
    private let old = "Text(\"old\")", new = "Text(\"new\")"

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = try folder()
        try bundle(old)
    }

    override func tearDown() {
        for updates in kept { updates.store?.onChange = nil }
        kept = []
        (LoomDownloadedScreens.provider, LoomDownloadedScreens.report, LoomDownloadedScreens.added, LoomScreenResolver.versioning, LoomScreenResolver.activeSkin) = (nil, nil, nil, nil, nil)
        super.tearDown()
    }

    private func compiled(_ source: String) throws -> Data { try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, trust: .app).encoded() }

    private func bundle(_ source: String) throws {
        let screens = root.appendingPathComponent("Resources/ChatUI_ChatUI.bundle/Loom")
        try FileManager.default.createDirectory(at: screens, withIntermediateDirectories: true)
        try compiled(source).write(to: screens.appendingPathComponent("chat.info.loomb"))
        try Data(source.utf8).write(to: screens.appendingPathComponent("chat.info.loom"))
    }

    private func stamp(_ key: Data?, build: String = "100", without missing: String = "") -> AppStamp {
        var info: [String: Any] = ["TGLoomFlavour": "beta", "TGLoomABI": Release.abi, "CFBundleVersion": build]
        info["SUPublicEDKey"] = key?.base64EncodedString()
        info[missing] = nil
        return AppStamp(info)
    }

    @discardableResult
    private func launched(_ stamp: AppStamp, resolver: LoomScreenResolver? = nil, context: @escaping AppScreenUpdates.Context = { nil }) -> AppScreenUpdates {
        let updates = AppScreenUpdates(resolver: resolver ?? environment.resolver, stamp: stamp, source: .init(stamp, folder: root, bundles: root.appendingPathComponent("Resources")),
                                       verify: { Ed25519.isValidSignature($1, for: $0, publicKey: $2) }, context: context)
        updates.channel = channel
        updates.prelude.cacheRoot = root
        updates.install()
        kept.append(updates)
        return updates
    }

    private func outcome(_ release: Release, stamp given: AppStamp? = nil) throws -> LoomUpdater.Outcome? {
        channel.release = try release.posted()
        let updates = launched(given ?? stamp(key.publicKey))
        var outcome: LoomUpdater.Outcome?
        LoomUpdater.shared?.onOutcome = { value in DispatchQueue.main.async { outcome = value } }
        updates.accountReady()
        waitUntil("The check ends") { outcome != nil }
        LoomUpdater.shared?.onOutcome = nil
        return outcome
    }

    private func assertRefused(_ outcome: LoomUpdater.Outcome?, file: StaticString = #filePath, line: UInt = #line) {
        guard case .failed? = outcome else { return XCTFail("\(String(describing: outcome))", file: file, line: line) }
        XCTAssertNil(LoomDownloadedScreens.provider?("chat.info"), file: file, line: line)
        XCTAssertNil(AppScreenUpdates.string("Alert.OK"), file: file, line: line)
    }

    private func release() throws -> Release { Release(screen: try compiled(new), key: key) }

    func testASignedPostBringsItsScreenAndItsTextsAndBothAreThereAfterARestart() throws {
        guard case .installed? = try outcome(release()) else { return XCTFail("Nothing was installed") }
        XCTAssertEqual(LoomDownloadedScreens.provider?("chat.info"), try compiled(new))
        XCTAssertEqual(AppScreenUpdates.localized("Alert.OK"), "Fine")
        XCTAssertEqual(LoomScreenResolver.versioning?.screen("chat.info"), LoomUpdateFormat.sha256(try compiled(new)))
        channel.release = nil
        kept.last?.store?.disarmAll()
        let asked = channel.searches
        launched(stamp(key.publicKey))
        XCTAssertEqual(LoomDownloadedScreens.provider?("chat.info"), try compiled(new))
        waitUntil("The texts are back") { AppScreenUpdates.string("Alert.OK") == "Fine" }
        XCTAssertEqual(channel.searches, asked)
    }

    func testAnotherSignatureIsRefused() throws {
        var index = try release(), archive = index
        index.indexKey = Ed25519.SigningKey()
        archive.archiveKey = Ed25519.SigningKey()
        assertRefused(try outcome(index))
        assertRefused(try outcome(archive))
    }

    func testAnotherBuildIsRefused() throws {
        var index = try release(), manifest = index, abi = index
        index.build = "101"
        manifest.manifestBuild = "101"
        abi.manifestABI = String(repeating: "b", count: 64)
        XCTAssertEqual(try outcome(index), .current(0))
        XCTAssertNil(LoomDownloadedScreens.provider?("chat.info"))
        assertRefused(try outcome(manifest))
        assertRefused(try outcome(abi))
    }

    func testADamagedFileIsRefusedWhenItArrivesAndWhenItIsReadAgain() throws {
        var damaged = try release()
        damaged.damaged = true
        assertRefused(try outcome(damaged))
        guard case .installed? = try outcome(release()) else { return XCTFail("Nothing was installed") }
        let archive = root.appendingPathComponent("Telegram Loom Updates/beta/100/5/archive.zip")
        var bytes = try Data(contentsOf: archive)
        bytes[bytes.count / 2] ^= 1
        try bytes.write(to: archive)
        channel.release = nil
        launched(stamp(key.publicKey))
        XCTAssertNil(LoomDownloadedScreens.provider?("chat.info"))
        XCTAssertNil(AppScreenUpdates.string("Alert.OK"))
    }

    func testABuildWithoutAKeyOrAStampLoadsNothing() throws {
        guard case .installed? = try outcome(release()) else { return XCTFail("Nothing was installed") }
        for incomplete in [stamp(nil), stamp(Data([1, 2, 3]))] + ["TGLoomFlavour", "TGLoomABI", "CFBundleVersion"].map({ stamp(key.publicKey, without: $0) }) {
            LoomDownloadedScreens.provider = nil
            let updates = launched(incomplete)
            XCTAssertNil(updates.store)
            XCTAssertNil(updates.baseline)
            XCTAssertNil(LoomDownloadedScreens.provider)
            XCTAssertEqual(LoomScreenResolver.versioning?.screen("chat.info"), "")
        }
    }

    func testANewPostStartsOneCheck() throws {
        let context = try account(), id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(7))
        func post(_ message: Int32) {
            _ = context.engine.messages.debugApplySampleUpdates { transaction in
                let name = CachedResolvedByNamePeer(peerId: id, timestamp: Int32(Date().timeIntervalSince1970))
                transaction.putItemCacheEntry(id: EngineItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.resolvedByNamePeers, key: CachedResolvedByNamePeer.key(name: AppScreenUpdates.Source.channel)), entry: EngineCodableEntry(name)!)
                updatePeersCustom(transaction: transaction, peers: [TelegramChannel(id: id, accessHash: .personal(1), title: "Updates", username: AppScreenUpdates.Source.channel, photo: [], creationDate: 0, version: 0, participationStatus: .left,
                                                                                   info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                                                                                   nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                                                                                   verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)], update: { $1 })
                _ = transaction.addMessages([EngineTestStoreMessage(id: EngineMessage.Id(peerId: id, namespace: Namespaces.Message.Cloud, id: message), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: message, flags: [.Incoming],
                                                          tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id, text: "", attributes: [], media: [])], location: .UpperHistoryBlock)
            }.start()
        }
        post(1)
        let updates = launched(stamp(key.publicKey)) { context }
        updates.watch.settle = 0.3
        updates.accountReady()
        waitUntil("The start checks once") { channel.searches == 1 }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        XCTAssertEqual(channel.searches, 1)
        post(2)
        post(3)
        waitUntil("The new posts are noticed") { channel.searches == 2 }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        XCTAssertEqual(channel.searches, 2)
    }

    func testAPersonsChangeMovesToTheNextBuildAndOneThatDoesNotFitIsReported() throws {
        func page(_ first: String, _ last: String) -> String { "VStack {\n    Text(\"\(first)\")\n    Text(\"a\")\n    Text(\"b\")\n    Text(\"c\")\n    Text(\"\(last)\")\n}\n" }
        let resolver = LoomScreenResolver(directory: root.appendingPathComponent("Changes"), prelude: nil)
        try bundle(page("one", "two"))
        launched(stamp(key.publicKey), resolver: resolver)
        try resolver.writeOverride(id: "chat.info", source: page("mine", "two"), baseSource: page("one", "two"))
        try bundle(page("one", "three"))
        launched(stamp(key.publicKey, build: "101"), resolver: resolver).versions.reconcile()
        let change = root.appendingPathComponent("Changes/chat.info.loom")
        waitUntil("The change is carried over") { (try? String(contentsOf: change, encoding: .utf8)) == page("mine", "three") }
        try bundle(page("other", "three"))
        let updates = launched(stamp(key.publicKey, build: "102"), resolver: resolver)
        var due: [String] = []
        updates.versions.onPending = { due = $0.map(\.id) }
        updates.versions.reconcile()
        waitUntil("The person's change waits") { due == ["chat.info"] }
    }

    func testThePersonsComponentsReachTheScreensOfTheApp() throws {
        let changed = LoomUIEnvironment(overrides: root.appendingPathComponent("Changes")) { LoomUIContext(theme: .light, localize: { $0 }) }
        try bundle("RowTitle(text: \"old\")")
        try changed.resolver.writeComponents("component RowTitle(text) { Text(\"mine\") }")
        let updates = launched(stamp(key.publicKey), resolver: changed.resolver)
        updates.prelude.launch()
        var screens: Int?
        changed.resolver.userPrelude?.onWarm = { summary in DispatchQueue.main.async { screens = summary.screens } }
        updates.accountReady()
        waitUntil("The screens are compiled with the person's components") { screens == 1 }
    }

    private func useSkin(_ changes: String = "Changes") -> LoomUIEnvironment {
        let source = root.appendingPathComponent("sample.tgskin")
        LoomScreenResolver.activeSkin = {
            LoomScreenResolver.Skin(prelude: "component RowTitle(text) { Text(\"skin\") }", source: source, isLocked: { _ in false }, replacement: { _ in nil }, failed: { _ in false })
        }
        return LoomUIEnvironment(overrides: root.appendingPathComponent(changes)) { LoomUIContext(theme: .light, localize: { $0 }) }
    }

    func testScreensThatNoStartHasCompiledYetDoNotWaitForTheAccount() throws {
        try bundle("RowTitle(text: \"old\")")
        let changed = useSkin(), prelude = launched(stamp(key.publicKey), resolver: changed.resolver).prelude
        prelude.launch()
        var screens: Int?
        changed.resolver.userPrelude?.onWarm = { summary in DispatchQueue.main.async { screens = summary.screens } }
        waitUntil("The screens are compiled before the account is ready") { screens == 1 }
    }

    func testTheFirstStartOpensThePagesThatCameWithTheApp() throws {
        try bundle("RowTitle(text: \"old\")")
        let changed = useSkin(), other = useSkin("Other"), packing = LoomUserPrelude(), resources = root.appendingPathComponent("Resources")
        var signing = changed.resolver
        signing.signer = LoomUserPrelude.bundledSigner
        packing.install(resolver: signing, abi: LoomUserPrelude.bundledABI(build: "100"), cacheDirectory: resources.appendingPathComponent("OfficialPages"), servedKey: { _ in "" }, screens: {
            $0([LoomUserPrelude.Screen(id: "chat.info") { try? Data(contentsOf: resources.appendingPathComponent("ChatUI_ChatUI.bundle/Loom/chat.info.loom")) }])
        })
        XCTAssertTrue(packing.waitUntilIdle())
        launched(stamp(key.publicKey), resolver: changed.resolver).prelude.launch()
        XCTAssertEqual(changed.resolver.userPrelude?.isPrimed, true)
        launched(stamp(key.publicKey, build: "101"), resolver: other.resolver).prelude.launch()
        XCTAssertEqual(other.resolver.userPrelude?.isPrimed, false, "The pages of another build are not used")
        XCTAssertEqual(other.resolver.userPrelude?.waitUntilIdle(), true)
    }
}

private struct Release {
    static let abi = String(repeating: "a", count: 64)
    let screen: Data
    var indexKey: Ed25519.SigningKey, archiveKey: Ed25519.SigningKey
    var build = "100", manifestBuild = "100", manifestABI = Release.abi, damaged = false

    init(screen: Data, key: Ed25519.SigningKey) { (self.screen, indexKey, archiveKey) = (screen, key, key) }

    func posted() throws -> (index: Data, archive: Data) {
        let manifest = try json(["format": "telegram-loom-update-v1", "kind": "update", "flavour": "beta", "appBuild": manifestBuild, "revision": 5, "abi": manifestABI, "revert": false, "commit": "0123456789", "createdAt": "2026-12-25T00:00:00Z",
                                 "files": [["id": "chat.info", "sha256": LoomUpdateFormat.sha256(screen), "size": screen.count]], "strings": ["Alert.OK": "Fine"]])
        var archive = Self.zip([("manifest.json", manifest), ("chat.info.loomb", screen)])
        let update: [String: Any] = ["revision": 5, "message": 77, "size": archive.count, "sha256": LoomUpdateFormat.sha256(archive), "signature": try archiveKey.signature(for: archive).base64EncodedString(), "revert": false]
        let content = try json(["format": "telegram-loom-index-v1", "updatedAt": "2026-12-25T00:00:00Z", "flavour": "beta", "sequence": 1, "builds": [["flavour": "beta", "appBuild": build, "abi": Self.abi, "update": update]]]) + Data("\n".utf8)
        let signature = try indexKey.signature(for: content).base64EncodedString()
        if damaged { archive[archive.count / 2] ^= 1 }
        return (content + Data("<!-- telegram-loom-signature:\nedSignature: \(signature)\nlength: \(content.count)\n-->\n".utf8), archive)
    }

    private func json(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value, options: .sortedKeys) }

    private static func zip(_ files: [(name: String, data: Data)]) -> Data {
        func fields(_ values: [(Int, Int)]) -> Data { Data(values.flatMap { value, bytes in (0..<bytes).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }) }
        var body = Data(), directory = Data()
        for (name, data) in files {
            let offset = body.count, common = [(20, 2), (0, 2), (0, 2), (0, 2), (0x21, 2), (0, 4), (data.count, 4), (data.count, 4), (name.utf8.count, 2), (0, 2)]
            body += fields([(0x0403_4b50, 4)] + common) + Data(name.utf8) + data
            directory += fields([(0x0201_4b50, 4), (0x0314, 2)] + common + [(0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)]) + Data(name.utf8)
        }
        return body + directory + fields([(0x0605_4b50, 4), (0, 4), (files.count, 2), (files.count, 2), (directory.count, 4), (body.count, 4), (0, 2)])
    }
}

private final class Posts: LoomUpdateChannel {
    private let lock = NSLock()
    private var count = 0
    var release: (index: Data, archive: Data)?
    var searches: Int { lock.withLock { count } }

    func documents(matching query: String, limit: Int, _ completion: @escaping ([LoomChannelDocument]?) -> Void) -> () -> Void {
        if query.isEmpty { lock.withLock { count += 1 } }
        completion(release.map { [LoomChannelDocument(message: 5, name: "loom-index-beta.json", size: $0.index.count)] })
        return {}
    }

    func fetchArchive(message: Int32, _ completion: @escaping (URL?) -> Void) -> () -> Void {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tg-update-" + UUID().uuidString), file = folder.appendingPathComponent("file")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let written = release.flatMap { try? (message == 5 ? $0.index : $0.archive).write(to: file) }
        completion(written.map { file })
        return {}
    }
}
