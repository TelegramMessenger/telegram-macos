import XCTest
import CryptoKit
@testable import EmojiData

final class EmojiDataTests: XCTestCase {
    private func emoji264() throws -> [[String]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/emoji264.txt")
        let text = try String(contentsOf: url)
        var seen = Set<String>()
        return text.components(separatedBy: "\n\n").prefix(8).map { $0.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty && seen.insert(EmojiOrdering.key($0)).inserted } }
    }

    private static let sharedInventory: (EmojiFontInventory, TimeInterval) = {
        let start = CFAbsoluteTimeGetCurrent()
        let inventory = EmojiPanelStore.enumerateFont(.bundled)
        return (inventory, CFAbsoluteTimeGetCurrent() - start)
    }()

    func testGlyphNamesBuildSequences() {
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F3C3.0.M"), "\u{1F3C3}\u{200D}\u{2642}\u{FE0F}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F3C3.3.W.u27A1"), "\u{1F3C3}\u{1F3FD}\u{200D}\u{2640}\u{FE0F}\u{200D}\u{27A1}\u{FE0F}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F468_u2695.2"), "\u{1F468}\u{1F3FC}\u{200D}\u{2695}\u{FE0F}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F1E6_u1F1FA"), "\u{1F1E6}\u{1F1FA}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u0023_u20E3"), "#\u{FE0F}\u{20E3}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F9D1_u1F91D_u1F9D1.13"), "\u{1F9D1}\u{1F3FB}\u{200D}\u{1F91D}\u{200D}\u{1F9D1}\u{1F3FD}")
        XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: "u1F468.0.u2764.L"))
        XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: "silhouette.u1F9D1.u1F9D1.R"))
        XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: "u1F3FB"))
    }

    func testFontInventoryCoversEmoji264() throws {
        let (inventory, duration) = EmojiDataTests.sharedInventory
        let missing = try emoji264().joined().filter { !inventory.contains($0) }
        print("font inventory: \(inventory.sequences.count) emoji in \(Int(duration * 1000)) ms; missing from emoji264: \(missing.joined(separator: " "))")
        XCTAssertEqual(missing, [])
    }

    func testFontInventoryCoversEveryOlderList() throws {
        let inventory = EmojiDataTests.sharedInventory.0
        for name in ["emoji", "emoji1014", "emoji1016", "emoji14", "emoji144"] {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).txt")
            var encoding = String.Encoding.utf8
            let text = try String(contentsOf: url, usedEncoding: &encoding)
            let missing = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty && !inventory.contains($0) }
            XCTAssertEqual(missing, [], name)
        }
    }

    func testPanelKeepsEmoji264OrderOnThisSystem() throws {
        let panel = EmojiPanel.build(ordering: .bundled, inventory: EmojiDataTests.sharedInventory.0)
        let lists = try emoji264()
        for (index, list) in lists.enumerated() {
            let keys = Set(list.map(EmojiOrdering.key))
            XCTAssertEqual(panel.categories[index].filter { keys.contains(EmojiOrdering.key($0)) }, list, "category \(index)")
        }
        let added = zip(panel.categories, lists).map { category, list -> [String] in
            let keys = Set(list.map(EmojiOrdering.key))
            return category.filter { !keys.contains(EmojiOrdering.key($0)) }
        }
        print("emoji the panel shows beyond emoji264: \(added.map { $0.joined(separator: " ") })")
    }

    func testPanelOrderIsDeterministic() {
        let inventory = EmojiDataTests.sharedInventory.0
        let shuffled = EmojiFontInventory(sequences: Dictionary(uniqueKeysWithValues: inventory.sequences.shuffled().map { ($0.key, $0.value) }))
        XCTAssertEqual(EmojiPanel.build(ordering: .bundled, inventory: inventory), EmojiPanel.build(ordering: .bundled, inventory: shuffled))
    }

    func testUnknownEmojiAreInferred() {
        let ordering = EmojiOrdering(version: 1, categories: [["😀"], ["🐦"], ["🍎"], ["⚽"], ["🚗"], ["💡"], ["❤️"], ["🏁"]], excluded: ["👪"])
        let values = ["😀", "🐦", "🐦\u{200D}🔥", "🫨", "🇦🇨", "🪇", "🛻", "👪", "🍋\u{200D}🟩", "\u{1F44D}\u{1F3FB}", "⚽"]
        let inventory = EmojiFontInventory(sequences: Dictionary(uniqueKeysWithValues: values.map { (EmojiOrdering.key($0), $0) }))
        let panel = EmojiPanel.build(ordering: ordering, inventory: inventory)
        XCTAssertEqual(panel.categories[EmojiCategory.people.rawValue], ["😀", "🫨"])
        XCTAssertEqual(panel.categories[EmojiCategory.animals.rawValue], ["🐦", "🐦\u{200D}🔥"])
        XCTAssertEqual(panel.categories[EmojiCategory.food.rawValue], ["🍋\u{200D}🟩"])
        XCTAssertEqual(panel.categories[EmojiCategory.activity.rawValue], ["⚽", "🪇"])
        XCTAssertEqual(panel.categories[EmojiCategory.travel.rawValue], ["🛻"])
        XCTAssertEqual(panel.categories[EmojiCategory.flags.rawValue], ["🇦🇨"])
        XCTAssertFalse(panel.categories.joined().contains("👪"))
        XCTAssertFalse(panel.categories.joined().contains("\u{1F44D}\u{1F3FB}"))
    }

    func testCacheIsKeyedByOSBuild() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("emoji-panel-test-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        var builds = 0
        let enumerate: (EmojiOrdering) -> EmojiFontInventory = { ordering in
            builds += 1
            return EmojiFontInventory(sequences: ["😀": "😀"])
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
            var start = CFAbsoluteTimeGetCurrent()
            _ = store.panel()
            cold = CFAbsoluteTimeGetCurrent() - start
            start = CFAbsoluteTimeGetCurrent()
            _ = EmojiPanelStore(directory: directory).panel()
            warm = CFAbsoluteTimeGetCurrent() - start
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertFalse(onMain)
        print("emoji panel: cold build \(Int(cold * 1000)) ms (enumeration \(Int(store.lastBuildDuration * 1000)) ms), cached load \(Int(warm * 1000)) ms")
    }

    func testBundledOrderingIsValid() throws {
        XCTAssertNoThrow(try EmojiOrdering.bundled.validate())
    }

    private func payload(version: Int, categories: [String]? = nil, excluded: String = "") -> Data {
        let categories = categories ?? EmojiOrdering.bundled.categories.map { $0.joined(separator: " ") }
        let object: [String: Any] = ["version": version, "categories": categories, "excluded": excluded]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    func testRemoteOrderingSignature() throws {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation
        let data = payload(version: 2)
        let signature = try key.signature(for: data)
        let ordering = try EmojiOrdering.remote(data: data, signature: signature, publicKey: publicKey, newerThan: 1)
        XCTAssertEqual(ordering.version, 2)

        var tampered = data
        tampered[tampered.count / 2] ^= 0x01
        XCTAssertThrowsError(try EmojiOrdering.remote(data: tampered, signature: signature, publicKey: publicKey, newerThan: 1)) { XCTAssertEqual($0 as? EmojiOrderingError, .badSignature) }
        XCTAssertThrowsError(try EmojiOrdering.remote(data: data, signature: signature, newerThan: 1)) { XCTAssertEqual($0 as? EmojiOrderingError, .badSignature) }
    }

    func testRemoteOrderingRefusesRollback() throws {
        let key = Curve25519.Signing.PrivateKey()
        let data = payload(version: 1)
        XCTAssertThrowsError(try EmojiOrdering.remote(data: data, signature: try key.signature(for: data), publicKey: key.publicKey.rawRepresentation, newerThan: 1)) { XCTAssertEqual($0 as? EmojiOrderingError, .notNewer) }
    }

    func testRemoteOrderingRejectsNonEmoji() throws {
        let key = Curve25519.Signing.PrivateKey()
        func check(_ data: Data, _ expected: EmojiOrderingError) throws {
            XCTAssertThrowsError(try EmojiOrdering.remote(data: data, signature: try key.signature(for: data), publicKey: key.publicKey.rawRepresentation, newerThan: 1)) { XCTAssertEqual($0 as? EmojiOrderingError, expected) }
        }
        var categories = EmojiOrdering.bundled.categories.map { $0.joined(separator: " ") }
        categories[0] = "😀 hello"
        try check(payload(version: 2, categories: categories), .invalidEmoji("hello"))
        categories[0] = "😀 \u{202E}😀"
        try check(payload(version: 2, categories: categories), .invalidEmoji("\u{202E}😀"))
        categories[0] = "😀 1"
        try check(payload(version: 2, categories: categories), .invalidEmoji("1"))
        categories[0] = "😀 😀"
        try check(payload(version: 2, categories: categories), .duplicate("😀"))
        try check(payload(version: 2, categories: Array(categories.prefix(7))), .categoryCount)
        try check(payload(version: 2, categories: [String](repeating: "😀", count: 8).enumerated().map { _, _ in String(repeating: "😀 ", count: 2001) }), .tooManyEmoji)
        let big = Data(repeating: 0x20, count: EmojiOrdering.maximumSize + 1)
        try check(big, .tooLarge)
        try check(Data("{\"version\":2}".utf8), .malformed)
    }

    func testEmojiSequenceRules() {
        XCTAssertTrue(EmojiOrdering.isEmojiSequence("#\u{FE0F}\u{20E3}"))
        XCTAssertTrue(EmojiOrdering.isEmojiSequence("🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"))
        XCTAssertTrue(EmojiOrdering.isEmojiSequence("👩\u{1F3FD}\u{200D}🚀"))
        XCTAssertFalse(EmojiOrdering.isEmojiSequence("\u{200D}😀"))
        XCTAssertFalse(EmojiOrdering.isEmojiSequence("😀\n"))
        XCTAssertFalse(EmojiOrdering.isEmojiSequence("#"))
        XCTAssertFalse(EmojiOrdering.isEmojiSequence(String(repeating: "😀", count: 17)))
    }
}
