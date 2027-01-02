#if canImport(PlatformMac)
import PlatformMac
#endif
import XCTest
import ContentDigest
@testable import TelegramHelpers

final class EmojiDataTests: XCTestCase {
    private func plain(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.value != 0xFE0F }))
    }

    private func emoji264() throws -> [[String]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/emoji264.txt")
        let text = try String(contentsOf: url)
        var seen = Set<String>()
        return text.components(separatedBy: "\n\n").prefix(8).map { $0.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty && seen.insert(plain($0)).inserted } }
    }

    private static let sharedInventory: (EmojiFontInventory, TimeInterval) = {
        let start = Date()
        let inventory = EmojiFontInventory.load(.bundled, panelOnly: false)
        return (inventory, Date().timeIntervalSince(start))
    }()

    private func requireEmojiFont() throws {
        #if !os(macOS)
        try XCTSkipIf(GlyphChecker().font.glyphCount == 0, "needs the Apple Color Emoji font")
        #endif
    }

    func testGlyphCheckerKeepsFontAndSequenceBoundariesAcrossChecks() throws {
        try requireEmojiFont()
        let checker = GlyphChecker()
        for _ in 0 ..< 2 {
            XCTAssertTrue(checker.isSingleGlyph("😀"))
            XCTAssertFalse(checker.isSingleGlyph("😀😀"))
            XCTAssertFalse(checker.isSingleGlyph(""))
            XCTAssertTrue(checker.isSingleGlyph("👩🏽‍🚀"))
            XCTAssertFalse(checker.isSingleGlyph("A"))
            XCTAssertFalse(checker.isSingleGlyph("😀😀😀😀😀"))
            XCTAssertTrue(checker.isSingleGlyph("❤️"))
        }
    }

    func testSharedGlyphComponentsDoNotChangeSequenceAcceptance() throws {
        try requireEmojiFont()
        let checker = GlyphChecker()
        let sequences = ["🫱🏻‍🫲🏿", "🫱🏻‍🫲🏽", "🫱🏽‍🫲🏿", "👩🏾‍🤝‍👨🏻", "🧑🏻‍🤝‍🧑🏿", "🫱🏻🫲🏿", "🫱🏻", "🫱🏻A", "😀😀", "😀"]
        let expected = sequences.map { GlyphChecker().isSingleGlyph($0) }
        for index in Array(sequences.indices) + sequences.indices.reversed() {
            XCTAssertEqual(checker.isSingleGlyph(sequences[index]), expected[index], sequences[index])
        }
    }

    func testFontInventoryCoversEmoji264() throws {
        try requireEmojiFont()
        let (inventory, duration) = EmojiDataTests.sharedInventory
        let found = Set(inventory.sequences.map(plain))
        let missing = try emoji264().joined().filter { !found.contains(plain($0)) }
        print("font inventory: \(inventory.sequences.count) emoji in \(Int(duration * 1000)) ms; missing from emoji264: \(missing.joined(separator: " "))")
        XCTAssertEqual(missing, [])
    }

    func testFontInventoryCoversEveryOlderList() throws {
        try requireEmojiFont()
        let found = Set(EmojiDataTests.sharedInventory.0.sequences.map(plain))
        for name in ["emoji", "emoji1014", "emoji1016", "emoji14", "emoji144"] {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).txt")
            var encoding = String.Encoding.utf8
            let text = try String(contentsOf: url, usedEncoding: &encoding)
            let missing = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty && !found.contains(plain($0)) }
            XCTAssertEqual(missing, [], name)
        }
    }

    func testPanelKeepsEmoji264OrderOnThisSystem() throws {
        try requireEmojiFont()
        let panel = EmojiPanel.build(ordering: .bundled, inventory: EmojiDataTests.sharedInventory.0)
        let lists = try emoji264()
        for (index, list) in lists.enumerated() {
            let keys = Set(list.map(plain))
            XCTAssertEqual(panel.categories[index].filter { keys.contains(plain($0)) }, list, "category \(index)")
        }
        let added = zip(panel.categories, lists).map { category, list -> [String] in
            let keys = Set(list.map(plain))
            return category.filter { !keys.contains(plain($0)) }
        }
        print("emoji the panel shows beyond emoji264: \(added.map { $0.joined(separator: " ") })")
    }

    func testDefaultPanelMatchesFullFontInventoryAndDiskCache() {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("emoji-panel-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let expected = EmojiPanel.build(ordering: .bundled, inventory: EmojiDataTests.sharedInventory.0)
        let store = EmojiPanelStore(directory: directory)
        let fresh = store.panel()
        XCTAssertEqual(fresh.categories.map { $0.map { Array($0.utf8) } }, expected.categories.map { $0.map { Array($0.utf8) } })
        XCTAssertEqual(store.panel(), expected)
        let cached = EmojiPanelStore(directory: directory, enumerate: { _ in
            XCTFail("Expected the cached panel")
            return EmojiFontInventory(sequences: [])
        })
        XCTAssertEqual(cached.panel(), expected)
    }

    func testExplicitlyOrderedSkinTonesStayInThePanel() throws {
        try requireEmojiFont()
        let order = EmojiOrdering(version: 1, categories: ["👍🏿 👩🏽‍🚀", "", "", "", "", "", "", ""], excluded: "👍")
        let inventory = EmojiFontInventory.load(order, panelOnly: false)
        let filtered = EmojiFontInventory.load(order, panelOnly: true)
        let panel = EmojiPanel.build(ordering: order, inventory: filtered)
        XCTAssertEqual(panel, EmojiPanel.build(ordering: order, inventory: inventory))
        XCTAssertEqual(Array(panel.categories[0].prefix(2)), ["👍🏿", "👩🏽‍🚀"])
        XCTAssertFalse(panel.categories.joined().contains("👍"))
        XCTAssertFalse(panel.categories.joined().contains("👍🏻"))
        XCTAssertTrue(inventory.sequences.contains("👍🏻"))
        XCTAssertFalse(filtered.sequences.contains("👍🏻"))
    }

    func testCacheIsKeyedByOSBuild() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("emoji-panel-test-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        var builds = 0
        let enumerate: (EmojiOrdering) -> EmojiFontInventory = { ordering in
            builds += 1
            return EmojiFontInventory(sequences: ["😀"])
        }
        _ = EmojiPanelStore(directory: directory, osBuild: { "25A100" }, enumerate: enumerate).panel()
        _ = EmojiPanelStore(directory: directory, osBuild: { "25A100" }, enumerate: enumerate).panel()
        XCTAssertEqual(builds, 1)
        _ = EmojiPanelStore(directory: directory, osBuild: { "25B200" }, enumerate: enumerate).panel()
        XCTAssertEqual(builds, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("panel-") }.count, 1)
    }

    func testEnumerationRunsOffMain() {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("emoji-panel-test-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let store = EmojiPanelStore(directory: directory)
        let done = expectation(description: "panel")
        var onMain = true
        var cold: TimeInterval = 0
        var warm: TimeInterval = 0
        DispatchQueue.global(qos: .utility).async {
            onMain = Thread.isMainThread
            var start = Date()
            _ = store.panel()
            cold = Date().timeIntervalSince(start)
            start = Date()
            _ = EmojiPanelStore(directory: directory).panel()
            warm = Date().timeIntervalSince(start)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertFalse(onMain)
        print("emoji panel: cold build \(Int(cold * 1000)) ms, cached load \(Int(warm * 1000)) ms")
    }

    private func payload(version: Int, categories: [String]? = nil, excluded: String = "") -> Data {
        let categories = categories ?? EmojiOrdering.bundled.categories
        let object: [String: Any] = ["version": version, "categories": categories, "excluded": excluded]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    func testRemoteOrderingSignature() throws {
        let key = Ed25519.SigningKey()
        let publicKey = key.publicKey
        let data = payload(version: 2)
        let signature = key.signature(for: data)
        let ordering = try EmojiOrdering.remote(data: data, signature: signature, publicKey: publicKey, newerThan: 1)
        XCTAssertEqual(ordering.version, 2)

        var tampered = data
        tampered[tampered.count / 2] ^= 0x01
        XCTAssertThrowsError(try EmojiOrdering.remote(data: tampered, signature: signature, publicKey: publicKey, newerThan: 1)) { XCTAssertEqual($0 as? EmojiOrderingError, .badSignature) }
        XCTAssertThrowsError(try EmojiOrdering.remote(data: data, signature: signature, newerThan: 1)) { XCTAssertEqual($0 as? EmojiOrderingError, .badSignature) }
    }

    func testRemoteOrderingRefusesRollback() throws {
        let key = Ed25519.SigningKey()
        let data = payload(version: 1)
        XCTAssertThrowsError(try EmojiOrdering.remote(data: data, signature: key.signature(for: data), publicKey: key.publicKey, newerThan: 1)) { XCTAssertEqual($0 as? EmojiOrderingError, .notNewer) }
    }

    func testRemoteOrderingRejectsNonEmoji() throws {
        let key = Ed25519.SigningKey()
        func check(_ data: Data, _ expected: EmojiOrderingError) throws {
            XCTAssertThrowsError(try EmojiOrdering.remote(data: data, signature: key.signature(for: data), publicKey: key.publicKey, newerThan: 1)) { XCTAssertEqual($0 as? EmojiOrderingError, expected) }
        }
        var categories = EmojiOrdering.bundled.categories
        categories[0] = "😀 hello"
        try check(payload(version: 2, categories: categories), .invalid)
        categories[0] = "😀 \u{202E}😀"
        try check(payload(version: 2, categories: categories), .invalid)
        categories[0] = "😀 1"
        try check(payload(version: 2, categories: categories), .invalid)
        categories[0] = "😀 😀"
        try check(payload(version: 2, categories: categories), .invalid)
        try check(payload(version: 2, categories: Array(categories.prefix(7))), .invalid)
        try check(payload(version: 2, categories: [String](repeating: "😀", count: 8).enumerated().map { _, _ in String(repeating: "😀 ", count: 2001) }), .invalid)
        let big = Data(repeating: 0x20, count: EmojiOrdering.maximumSize + 1)
        try check(big, .tooLarge)
        try check(Data("{\"version\":2}".utf8), .malformed)
    }

    func testPanelOnlyInventoryBuildsTheSamePanel() {
        let fullPanel = EmojiPanel.build(ordering: .bundled, inventory: EmojiDataTests.sharedInventory.0)
        let panelOnly = EmojiPanel.build(ordering: .bundled, inventory: EmojiFontInventory.load(.bundled, panelOnly: true))
        XCTAssertEqual(panelOnly, fullPanel)
    }

    func testInstallRemoteOrderingUpdatesCachedOrderingAndInvalidatesPanelAtomically() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("emoji-panel-install-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Ed25519.SigningKey()
        let publicKey = key.publicKey
        let store = EmojiPanelStore(directory: directory, osBuild: { "27A100" }, enumerate: { _ in
            EmojiFontInventory(sequences: ["😀", "😎"])
        })
        XCTAssertEqual(store.installedVersion, EmojiOrdering.bundled.version)
        let initialPanel = store.panel()
        XCTAssertTrue(initialPanel.categories[0].contains("😀"))

        var customCategories = Array(repeating: "", count: 8)
        customCategories[0] = "😎 😀"
        let version = EmojiOrdering.bundled.version + 1
        let data = payload(version: version, categories: customCategories)
        let signature = key.signature(for: data)
        let installed = try store.installRemoteOrdering(data: data, signature: signature, publicKey: publicKey)
        XCTAssertEqual(installed.version, version)
        XCTAssertEqual(store.installedVersion, version)
        XCTAssertEqual(store.ordering, installed)
        let updatedPanel = store.panel()
        XCTAssertEqual(updatedPanel.categories[0], ["😎", "😀"])
    }
}
