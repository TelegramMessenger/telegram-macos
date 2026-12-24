#if canImport(PlatformMac)
import PlatformMac
#endif
import XCTest
import ContentDigest
@testable import TelegramHelpers

final class EmojiDataTests: XCTestCase {
    private func emoji264() throws -> [[String]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/emoji264.txt")
        let text = try String(contentsOf: url)
        var seen = Set<String>()
        return text.components(separatedBy: "\n\n").prefix(8).map { $0.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty && seen.insert(EmojiOrdering.key($0)).inserted } }
    }

    private static let sharedInventory: (EmojiFontInventory, TimeInterval) = {
        let start = Date()
        let inventory = EmojiPanelStore.enumerateFont(.bundled, panelOnly: false)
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

    func testGlyphNamesBuildSequences() {
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F3C3.0.M", skipSkinTones: false), "\u{1F3C3}\u{200D}\u{2642}\u{FE0F}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F3C3.3.W.u27A1", skipSkinTones: false), "\u{1F3C3}\u{1F3FD}\u{200D}\u{2640}\u{FE0F}\u{200D}\u{27A1}\u{FE0F}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F468_u2695.2", skipSkinTones: false), "\u{1F468}\u{1F3FC}\u{200D}\u{2695}\u{FE0F}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F1E6_u1F1FA", skipSkinTones: false), "\u{1F1E6}\u{1F1FA}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u0023_u20E3", skipSkinTones: false), "#\u{FE0F}\u{20E3}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F9D1_u1F91D_u1F9D1.13", skipSkinTones: false), "\u{1F9D1}\u{1F3FB}\u{200D}\u{1F91D}\u{200D}\u{1F9D1}\u{1F3FD}")
        XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: "u1F468.0.u2764.L", skipSkinTones: false))
        XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: "silhouette.u1F9D1.u1F9D1.R", skipSkinTones: false))
        XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: "u1F3FB", skipSkinTones: false))
    }

    func testGlyphNameScalarWidthsAndModifierBoundaries() {
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u2764", skipSkinTones: false), "\u{2764}\u{FE0F}")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1f600", skipSkinTones: false), "😀")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u01F600", skipSkinTones: false), "😀")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F44D.5", skipSkinTones: false), "👍🏿")
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F468_u1F4BB", skipSkinTones: false), "👨‍💻")
        for name in ["", "u", "u123", "u0001234", "uD800", "u110000", "u1F468_bad", "u1F600.", "u1F600..M", "u1F44D.6", "u1F468_u1F4BB.77"] {
            XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: name, skipSkinTones: false), name)
        }
    }

    func testFontInventoryCoversEmoji264() throws {
        try requireEmojiFont()
        let (inventory, duration) = EmojiDataTests.sharedInventory
        let missing = try emoji264().joined().filter { inventory.sequences[EmojiOrdering.key($0)] == nil }
        print("font inventory: \(inventory.sequences.count) emoji in \(Int(duration * 1000)) ms; missing from emoji264: \(missing.joined(separator: " "))")
        XCTAssertEqual(missing, [])
    }

    func testFontInventoryCoversEveryOlderList() throws {
        try requireEmojiFont()
        let inventory = EmojiDataTests.sharedInventory.0
        for name in ["emoji", "emoji1014", "emoji1016", "emoji14", "emoji144"] {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).txt")
            var encoding = String.Encoding.utf8
            let text = try String(contentsOf: url, usedEncoding: &encoding)
            let missing = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty && inventory.sequences[EmojiOrdering.key($0)] == nil }
            XCTAssertEqual(missing, [], name)
        }
    }

    func testPanelKeepsEmoji264OrderOnThisSystem() throws {
        try requireEmojiFont()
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

    func testOrderingKeyRemovesOnlyEmojiPresentationSelectors() {
        for value in ["", "😀", "👩🏽‍🚀", "e\u{301}", "\u{FE0E}", "\u{FE0F}", "1️⃣", "🏳️‍🌈", "❤️‍🔥\u{FE0F}"] {
            let expected = value.unicodeScalars.filter { $0.value != 0xFE0F }
            XCTAssertEqual(Array(EmojiOrdering.key(value).unicodeScalars), Array(expected))
        }
    }

    func testPanelPreservesOrderingSpellingAndSortsNewSequencesByScalar() {
        let ordering = EmojiOrdering(version: 1, categories: [[], ["🐦", "❤️"], [], [], [], [], [], []], excluded: ["☀️"])
        let values = ["❤", "☀", "🐦‍🔥", "🐦‍⬛", "🐦‍⬛‍🔥", "🐦🏽"]
        let inventory = EmojiFontInventory(sequences: Dictionary(uniqueKeysWithValues: values.map { (EmojiOrdering.key($0), $0) }))
        let panel = EmojiPanel.build(ordering: ordering, inventory: inventory)
        XCTAssertEqual(panel.categories, [[], ["❤️", "🐦‍⬛", "🐦‍⬛‍🔥", "🐦‍🔥"], [], [], [], [], [], []])
    }

    func testNewSequencesUseTheFirstCategoryEvenWhenItsListedGlyphIsMissing() {
        let ordering = EmojiOrdering(version: 1, categories: [[], ["🐦‍🔥"], [], [], [], ["🐦‍⬛"], [], []], excluded: ["🐦‍🚀"])
        let values = ["🐦‍⬛‍🔥", "🐦‍🚀", "🐦‍⬛", "🐦", "🐦🏽"]
        let expected = [[], ["🐦", "🐦‍⬛‍🔥"], [], [], [], ["🐦‍⬛"], [], []]
        for sequences in [values, Array(values.reversed())] {
            let inventory = EmojiFontInventory(sequences: Dictionary(uniqueKeysWithValues: sequences.map { (EmojiOrdering.key($0), $0) }))
            XCTAssertEqual(EmojiPanel.build(ordering: ordering, inventory: inventory).categories, expected)
        }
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
            return EmojiFontInventory(sequences: [:])
        })
        XCTAssertEqual(cached.panel(), expected)
    }

    func testExplicitlyOrderedSkinTonesStayInThePanel() throws {
        try requireEmojiFont()
        let order = EmojiOrdering(version: 1, categories: [["👍🏿", "👩🏽‍🚀"], [], [], [], [], [], [], []], excluded: ["👍"])
        let inventory = EmojiPanelStore.enumerateFont(order, panelOnly: false)
        let filtered = EmojiPanelStore.enumerateFont(order, panelOnly: true)
        let panel = EmojiPanel.build(ordering: order, inventory: filtered)
        XCTAssertEqual(panel, EmojiPanel.build(ordering: order, inventory: inventory))
        XCTAssertEqual(Array(panel.categories[0].prefix(2)), ["👍🏿", "👩🏽‍🚀"])
        XCTAssertFalse(panel.categories.joined().contains("👍"))
        XCTAssertFalse(panel.categories.joined().contains("👍🏻"))
        XCTAssertNotNil(inventory.sequences[EmojiOrdering.key("👍🏻")])
        XCTAssertNil(filtered.sequences[EmojiOrdering.key("👍🏻")])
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

    func testBundledOrderingIsValid() throws {
        XCTAssertNoThrow(try EmojiOrdering.bundled.validate())
    }

    private func payload(version: Int, categories: [String]? = nil, excluded: String = "") -> Data {
        let categories = categories ?? EmojiOrdering.bundled.categories.map { $0.joined(separator: " ") }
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

    func testPanelOnlyInventorySkipsUnlistedSkinTonesWhilePreservingBaseAndOrderedEntries() {
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F3C3.0.M", skipSkinTones: true), "\u{1F3C3}\u{200D}\u{2642}\u{FE0F}")
        XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: "u1F3C3.3.W.u27A1", skipSkinTones: true))
        XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: "u1F44D.5", skipSkinTones: true))
        XCTAssertNil(EmojiFontInventory.sequence(forGlyphName: "u1F9D1_u1F91D_u1F9D1.13", skipSkinTones: true))
        XCTAssertEqual(EmojiFontInventory.sequence(forGlyphName: "u1F9D1_u1F91D_u1F9D1.06", skipSkinTones: true), EmojiFontInventory.sequence(forGlyphName: "u1F9D1_u1F91D_u1F9D1.06", skipSkinTones: false))

        let fullPanel = EmojiPanel.build(ordering: .bundled, inventory: EmojiDataTests.sharedInventory.0)
        let panelOnly = EmojiPanel.build(ordering: .bundled, inventory: EmojiPanelStore.enumerateFont(.bundled, panelOnly: true))
        XCTAssertEqual(panelOnly, fullPanel)
    }

    func testFingerprintMatchesJoinedUtf8Hash() {
        func reference(_ ordering: EmojiOrdering) -> String {
            var hash: UInt64 = 0xcbf29ce484222325
            for category in ordering.categories {
                for byte in category.joined(separator: " ").utf8 {
                    hash = (hash ^ UInt64(byte)) &* 0x100000001b3
                }
                hash = (hash ^ 0x0a) &* 0x100000001b3
            }
            for byte in ordering.excluded.joined(separator: " ").utf8 {
                hash = (hash ^ UInt64(byte)) &* 0x100000001b3
            }
            return String(format: "%016llx", hash)
        }
        XCTAssertEqual(EmojiOrdering.bundled.fingerprint, reference(.bundled))
        let custom = EmojiOrdering(version: 3, categories: [[], ["😀", "👩🏽‍🚀"], ["❤️"], [], [], [], [], ["🇦🇪"]], excluded: ["👪", "☀️"])
        XCTAssertEqual(custom.fingerprint, reference(custom))
    }

    func testInstallRemoteOrderingUpdatesCachedOrderingAndInvalidatesPanelAtomically() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("emoji-panel-install-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Ed25519.SigningKey()
        let publicKey = key.publicKey
        let store = EmojiPanelStore(directory: directory, osBuild: { "27A100" }, enumerate: { _ in
            EmojiFontInventory(sequences: ["😀": "😀", "😎": "😎"])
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
