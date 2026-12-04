import Foundation
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram
@testable import LoomStore

final class LoomStoreIsolationTests: XCTestCase {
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

    func testLabelsAreBoundedAndClean() {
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
        XCTAssertEqual(store.get(b, "secret"), nil)
        XCTAssertEqual(store.keys(b), ["shared"])
        XCTAssertEqual(store.get(a, "shared"), .int(1))
        XCTAssertNil(store.apply(b, [.clear]))
        XCTAssertEqual(store.keys(a), ["secret", "shared"], "clear in one namespace leaves the other alone")
        XCTAssertEqual(store.usage(b).keys, 0)
    }

    func testLibraryReachesOnlyItsNamespace() throws {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let mine = LoomStoreNamespace.document(id: "doc", publisher: .content(hash: "1", scope: ""))
        let other = LoomStoreNamespace.app(screen: "settings.privacy")
        loaded(store, mine, other)
        store.apply(other, [.set("pin", .string("1234"))])
        let source = """
        import store
        state seen = "none"
        state list = []
        on probe() {
            seen = store.get("pin") ?? "none"
            list = store.keys()
            store.set("mine", 1)
        }
        Text("\\(seen)")
        """
        let libraries = LoomTelegramLibraries.registry().merged(with: LoomStoreLibrary.make(store.session(mine)))
        let doc = try LoomCompiler.compile(source, libraries: libraries, trust: .untrusted)
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .untrusted)
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("probe"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "seen"), .string("none"))
        XCTAssertEqual(runtime.value(of: "list"), .list([]))
        XCTAssertEqual(store.get(mine, "mine"), .int(1))
        XCTAssertEqual(store.keys(other), ["pin"])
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

    func testUnboundDocumentGetsNothing() throws {
        let libraries = LoomTelegramLibraries.registry()
        let doc = try LoomCompiler.compile("import store\nstate v = 7\non probe() { store.set(\"k\", 1)\n v = store.get(\"k\") }\nText(\"x\")", libraries: libraries, trust: .untrusted)
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .untrusted)
        XCTAssertTrue(runtime.handle("probe"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "v"), .null)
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
            if file != "LoomStoreBackend.swift" {
                XCTAssertFalse(text.contains("FileManager"), "\(file) touches files")
            }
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
