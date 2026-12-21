import Foundation
import XCTest
import LoomCore
import LoomTelegram
@testable import LoomStore

final class LoomStoreIsolationTests: XCTestCase {
    func testRestoredUsageCountsUTF8KeysAndCanonicalValuesAtTheLimit() throws {
        let values: [String: Value] = ["é": .int(128), "🍎": .list([.string("A"), .bool(true)])]
        let sizes = try values.mapValues { try XCTUnwrap(LoomStoreCodec.encode($0)) }
        let bytes = sizes.reduce(0) { $0 + $1.key.utf8.count + $1.value.count }
        func load(_ limit: Int) -> LoomStore.LoadedEntries? {
            LoomStore.canonicalEntries(.record(["é": .int(128), "🍎": .list([.string("A"), .bool(true)])]), limits: LoomStoreLimits(maxBytes: limit, maxKeys: 2))
        }
        let restored = try XCTUnwrap(load(bytes))
        XCTAssertEqual(restored.entries.mapValues { $0.value }, values)
        XCTAssertEqual(restored.entries.mapValues { $0.data }, sizes)
        XCTAssertEqual(restored.bytes, bytes)
        XCTAssertNil(load(bytes - 1))
        XCTAssertNil(LoomStore.canonicalEntries(.record(["": .int(1)]), limits: LoomStoreLimits()))
        XCTAssertNil(LoomStore.canonicalEntries(.record(["a": .int(1)]), limits: LoomStoreLimits(maxKeys: 0)))
        XCTAssertEqual(LoomStore.canonicalEntries(.record([:]), limits: LoomStoreLimits(maxBytes: 0))?.bytes, 0)
    }

    func testRegistryRejectsMalformedHexWithoutIndexingPastTheLastCharacter() throws {
        let prefix = String(repeating: "a0", count: LoomStoreNamespace.idLength - 1)
        func decode(_ suffix: String) throws -> [LoomStoreRow]? {
            let data = try XCTUnwrap(LoomStoreCodec.encode(.list([.list([.string(prefix + suffix), .string("app"), .string("A"), .int(5), .int(1), .int(7)])])))
            return LoomStore.decodeRegistry(data, max: 1)
        }
        XCTAssertEqual(try decode("F9")?.first?.id.last, 249)
        XCTAssertEqual(try decode("bC")?.first?.id.last, 188)
        for suffix in ["0G", " 5", "f", "ff0", "+1", "-0", "é"] { XCTAssertNil(try decode(suffix), suffix) }
    }

    func testRegistryPreservesSortedOrderAcrossAllByteBoundaries() throws {
        let allBytes = stride(from: 0, to: 256, by: 32).map { start in
            LoomStoreRow(id: Data((start..<(start + 32)).map { UInt8($0) }), kind: .app, label: "A", bytes: 5, keys: 1, updated: 7)
        }
        let expected = allBytes.map { row -> Value in
            .list([.string(row.id.map { String(format: "%02x", $0) }.joined()), .string("app"), .string("A"), .int(5), .int(1), .int(7)])
        }
        let encoded = LoomStore.encodeRegistry(allBytes.reversed())
        XCTAssertEqual(encoded, try XCTUnwrap(LoomStoreCodec.encode(.list(expected))))
        XCTAssertEqual(LoomStore.decodeRegistry(encoded, max: allBytes.count), allBytes)
        let prefixed = (0..<300).map { index -> LoomStoreRow in
            var bytes = Data(repeating: 0xa0, count: LoomStoreNamespace.idLength + 3)
            bytes.append(contentsOf: [UInt8(index >> 8), UInt8(index & 255)])
            return LoomStoreRow(id: bytes.dropFirst(5), kind: .document, label: "é🌳\(index)", bytes: index, keys: 1, updated: 1700000000 + index)
        }
        let shuffled = prefixed.enumerated().map { prefixed[($0.offset * 137) % prefixed.count] }
        XCTAssertEqual(LoomStore.decodeRegistry(LoomStore.encodeRegistry(shuffled), max: prefixed.count), prefixed)
        XCTAssertEqual(LoomStore.encodeRegistry([]), try XCTUnwrap(LoomStoreCodec.encode(.list([]))))
    }

    func testNamespaceKindsAndPartsNeverCollide() {
        let ids: [LoomStoreNamespace] = [
            .app(screen: "settings.archive"),
            .override(screen: "settings.archive", signer: "k1"),
            .override(screen: "settings.archive", signer: "k2"),
            .widget(id: "settings.archive", publisher: .signer("k1")),
            .widget(id: "settings.archive", publisher: .content(hash: "k1", scope: "")),
            .document(id: "settings.archive", publisher: .signer("k1")),
            .widget(id: "a\u{0}b", publisher: .signer("c")),
            .widget(id: "a", publisher: .signer("b\u{0}c")),
            .widget(id: "w", publisher: .content(hash: "h", scope: "peer1")),
            .widget(id: "w", publisher: .content(hash: "h", scope: "peer2")),
        ]
        XCTAssertEqual(Set(ids.map { $0.id }).count, ids.count)
        XCTAssertEqual(LoomStoreNamespace.app(screen: "x"), LoomStoreNamespace.app(screen: "x"))
        XCTAssertTrue(ids.allSatisfy { $0.id.count == 32 })
    }

    func testKeyAndLabelScalarRulesAndByteBoundaries() throws {
        for byte in 0...127 {
            let text = String(try XCTUnwrap(Unicode.Scalar(byte)))
            let printable = (32...126).contains(byte)
            XCTAssertEqual(LoomStoreKey.isValid(text), printable)
            XCTAssertEqual(LoomStoreNamespace.cleanLabel("a" + text + "b"), printable ? "a" + text + "b" : "ab")
        }
        for forbidden in ["\u{85}", "\u{200d}", "\u{2028}", "\u{2029}", "\u{e000}", "\u{f0000}", "\u{10ffff}"] {
            XCTAssertFalse(LoomStoreKey.isValid("κ" + forbidden + "🍐"))
            XCTAssertEqual(LoomStoreNamespace.cleanLabel("κ" + forbidden + "🍐"), "κ🍐")
        }
        XCTAssertFalse(LoomStoreKey.isValid(""))
        XCTAssertEqual(LoomStoreNamespace.cleanLabel(""), "")
        let prefix = String(repeating: "a", count: 124)
        let label = prefix + "🍐"
        XCTAssertTrue(LoomStoreKey.isValid(label, maxBytes: 128))
        XCTAssertFalse(LoomStoreKey.isValid(label, maxBytes: 127))
        XCTAssertEqual(LoomStoreNamespace.cleanLabel(prefix + "\u{0}🍐a"), label)
        XCTAssertEqual(LoomStoreNamespace.cleanLabel(prefix + "b🍐a"), prefix + "b")
        let decomposed = String(repeating: "e\u{301}", count: 42) + "я"
        XCTAssertEqual(Array(LoomStoreNamespace.cleanLabel(decomposed).utf8), Array(decomposed.utf8))
        let ns = LoomStoreNamespace.widget(id: String(repeating: "é", count: 500) + "\u{7}\u{202e}", publisher: .signer("s"))
        XCTAssertLessThanOrEqual(ns.label.utf8.count, 128)
        XCTAssertFalse(ns.label.unicodeScalars.contains { $0.value == 7 || $0.value == 0x202e })
    }

    func testTwoNamespacesCannotSeeEachOther() {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let a = LoomStoreNamespace.widget(id: "notes", publisher: .signer("alice"))
        let b = LoomStoreNamespace.widget(id: "notes", publisher: .signer("mallory"))
        loaded(store, a, b)
        XCTAssertNil(store.apply(a, [.set("secret", .string("a-data")), .set("shared", .int(1))]))
        XCTAssertNil(store.apply(b, [.set("shared", .int(2))]))
        XCTAssertNil(store.get(b, "secret"))
        XCTAssertEqual(store.keys(b), ["shared"])
        XCTAssertEqual(store.get(a, "shared"), .int(1))
        XCTAssertNil(store.apply(b, [.clear]))
        XCTAssertEqual(store.keys(a), ["secret", "shared"], "clear in one namespace leaves the other alone")
        XCTAssertEqual(store.usage(b).keys, 0)
    }

    func testLibraryReachesOnlyItsNamespaceAndUnboundGetsNothing() throws {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let mine = LoomStoreNamespace.document(id: "doc", publisher: .content(hash: "1", scope: ""))
        let other = LoomStoreNamespace.app(screen: "settings.privacy")
        loaded(store, mine, other)
        store.apply(other, [.set("pin", .string("1234"))])
        let source = "import store\nstate seen = \"none\"\nstate list = []\non probe() { seen = store.get(\"pin\") ?? \"none\"\n list = store.keys()\n store.set(\"mine\", 1) }\nText(\"\\(seen)\")"
        let runtime = try makeRuntime(source, session: store.session(mine))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("probe"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "seen"), .string("none"))
        XCTAssertEqual(runtime.value(of: "list"), .list([]))
        XCTAssertEqual(store.get(mine, "mine"), .int(1))
        XCTAssertEqual(store.keys(other), ["pin"])
        let unbound = try makeRuntime("import store\nstate v = 7\non probe() { store.set(\"k\", 1)\n v = store.get(\"k\") }\nText(\"x\")")
        XCTAssertTrue(unbound.handle("probe"))
        _ = unbound.flush()
        XCTAssertEqual(unbound.value(of: "v"), .null)
    }

    func testStoreFunctionsTakeNoNamespaceAndAreDocumented() {
        let library = LoomTelegramLibraries.store
        XCTAssertEqual(Set(library.functions.map { $0.name }), ["store.get", "store.keys", "store.usage", "store.set", "store.remove", "store.clear", "store.flush", "store.watch"])
        for f in library.functions {
            XCTAssertEqual(f.access, .public, f.name)
            XCTAssertFalse(f.parameters.contains { $0.lowercased().contains("namespace") }, f.name)
            XCTAssertLessThanOrEqual(f.parameters.count, 2, f.name)
        }
    }

    func testPackageSourcesReachNoDatabaseOrFiles() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources/LoomStore")
        let files = try FileManager.default.contentsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".swift") }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for forbidden in ["import Postbox", "import TelegramCore", "import SwiftSignalKit", "ItemCacheEntryId", "Process(", "URLSession"] {
                XCTAssertFalse(text.contains(forbidden), "\(file) uses \(forbidden)")
            }
            if file != "LoomStoreBackend.swift" { XCTAssertFalse(text.contains("FileManager"), "\(file) touches files") }
        }
    }

    func testAppBackendUsesOnlyTheReservedCollection() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let backend = repo.appendingPathComponent("Telegram-Mac/packages-integration/hooks/LoomStorePostbox.swift")
        guard let text = try? String(contentsOf: backend, encoding: .utf8) else { throw XCTSkip("no app backend in this checkout") }
        XCTAssertEqual(text.components(separatedBy: "ItemCacheEntryId(collectionId: LoomStorePostbox.collectionId").count - 1, text.components(separatedBy: "ItemCacheEntryId(").count - 1, "every entry id uses the reserved collection")
        XCTAssertTrue(text.contains("static let collectionId: Int8 = -76"))
        for forbidden in ["clearItemCacheCollection", "setPreferencesEntry", "itemCache.clear", "account.", "engine."] {
            XCTAssertFalse(text.contains(forbidden), forbidden)
        }
        let calls = try NSRegularExpression(pattern: #"transaction\.(\w+)"#).matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        XCTAssertFalse(calls.isEmpty)
        XCTAssertEqual(Set(calls), ["retrieveItemCacheEntry", "putItemCacheEntry", "removeItemCacheEntry"], "the backend only touches item cache entries")
        var others: [String] = []
        let enumerator = FileManager.default.enumerator(at: repo.appendingPathComponent("packages"), includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if url.path.contains("/.build/") { enumerator?.skipDescendants(); continue }
            guard url.pathExtension == "swift", let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            if s.range(of: #"collectionId:\s*-"#, options: .regularExpression) != nil { others.append(url.lastPathComponent) }
        }
        XCTAssertEqual(others, [], "no other code uses a negative item cache collection")
    }
}
