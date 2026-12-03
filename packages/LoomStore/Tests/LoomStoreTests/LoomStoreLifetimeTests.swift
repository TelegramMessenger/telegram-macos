import Foundation
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram
@testable import LoomStore

final class LoomStoreLifetimeTests: XCTestCase {
    private let notes = LoomStoreNamespace.widget(id: "notes", publisher: .signer("alice"))
    private let screen = LoomStoreNamespace.app(screen: "settings.archive")

    func testMissingAssetServicePreservesLegacyNamespaceBytes() throws {
        let backend = LoomStoreMemoryBackend()
        let value = try XCTUnwrap(LoomStoreCodec.encode(.int(9)))
        let legacy = LoomStoreCodec.encodeBlob([("old", value)])
        backend.corrupt(notes.id, with: legacy)
        let store = LoomStore(backend: backend, isolatesPersistence: true)
        let finished = expectation(description: "Loading completes without installing an empty namespace")
        store.prepare(notes) { finished.fulfill() }
        wait(for: [finished], timeout: 5)
        XCTAssertFalse(store.isLoaded(notes))
        XCTAssertEqual(backend.blobs[notes.id], legacy)
        XCTAssertEqual(backend.commits, 0)
    }

    func testPersistsAcrossRelaunch() {
        let dir = scratchDirectory("relaunch")
        defer { try? FileManager.default.removeItem(at: dir) }
        do {
            let store = LoomStore(backend: LoomStoreDirectoryBackend(directory: dir))
            loaded(store, notes, screen)
            store.apply(notes, [.set("list", .list([.string("milk"), .string("eggs")])), .set("count", .int(2))])
            store.apply(screen, [.set("seen", .bool(true))])
            XCTAssertTrue(store.flushAndWait(timeout: 5))
        }
        let relaunched = LoomStore(backend: LoomStoreDirectoryBackend(directory: dir))
        loaded(relaunched, notes, screen)
        XCTAssertEqual(relaunched.get(notes, "list"), .list([.string("milk"), .string("eggs")]))
        XCTAssertEqual(relaunched.get(notes, "count"), .int(2))
        XCTAssertEqual(relaunched.get(screen, "seen"), .bool(true))
        var registry = false
        relaunched.whenRegistryLoaded { registry = true }
        spin(2) { registry }
        XCTAssertEqual(Set(relaunched.namespaces.map { $0.id }), [notes.id, screen.id])
        XCTAssertEqual(relaunched.namespaces.first { $0.id == notes.id }?.keys, 2)
    }

    func testSmallNamespacesArePreloadedBeforeFirstUse() {
        let backend = LoomStoreMemoryBackend()
        do {
            let store = LoomStore(backend: backend)
            loaded(store, notes)
            store.apply(notes, [.set("k", .int(1))])
            XCTAssertTrue(store.flushAndWait(timeout: 5))
        }
        let relaunched = LoomStore(backend: backend)
        spin(1) { relaunched.isLoaded(notes) }
        XCTAssertTrue(relaunched.isLoaded(notes))
        XCTAssertEqual(relaunched.get(notes, "k"), .int(1))
    }

    func testWritesAreBatched() {
        let backend = LoomStoreMemoryBackend()
        var c = LoomStoreConfiguration.default
        c.flushDelay = 0.1
        let store = LoomStore(backend: backend, configuration: c)
        loaded(store, screen)
        for i in 0..<50 { store.apply(screen, [.set("k\(i % 5)", .int(i))]) }
        spin(1) { backend.commits > 0 }
        spin(0.3)
        XCTAssertEqual(backend.commits, 1, "50 writes in one flush")
    }

    func testCorruptBlobLoadsEmptyAndIsReplaced() {
        let backend = LoomStoreMemoryBackend()
        backend.corrupt(notes.id, with: Data("LST1".utf8) + Data([0xff, 0xff, 0xff]))
        let store = LoomStore(backend: backend)
        loaded(store, notes)
        XCTAssertEqual(store.keys(notes), [])
        XCTAssertNil(store.apply(notes, [.set("k", .int(1))]))
        XCTAssertTrue(store.flushAndWait(timeout: 5))
        XCTAssertNotNil(LoomStoreCodec.decodeBlob(backend.blobs[notes.id]!, limits: LoomStoreLimits()))
    }

    func testUninstallRemovesDataAndRevokesSessions() {
        let dir = scratchDirectory("uninstall")
        defer { try? FileManager.default.removeItem(at: dir) }
        let other = LoomStoreNamespace.widget(id: "other", publisher: .signer("bob"))
        do {
            let store = LoomStore(backend: LoomStoreDirectoryBackend(directory: dir))
            loaded(store, notes, other)
            let session = store.session(notes)
            session.apply([.set("k", .int(1))]) { _, _ in XCTFail() }
            store.apply(other, [.set("k", .int(2))])
            XCTAssertTrue(store.flushAndWait(timeout: 5))
            store.remove(namespace: notes)
            XCTAssertNil(store.get(notes, "k"))
            var refused: LoomStoreError?
            session.apply([.set("k", .int(3))]) { e, _ in refused = e }
            XCTAssertEqual(refused, .unavailable, "an open session of an uninstalled widget can't write it back")
            XCTAssertNil(session.get("k"))
            XCTAssertTrue(store.flushAndWait(timeout: 5))
            XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(notes.id.map { String(format: "%02x", $0) }.joined()).path))
        }
        let relaunched = LoomStore(backend: LoomStoreDirectoryBackend(directory: dir))
        loaded(relaunched, notes, other)
        XCTAssertNil(relaunched.get(notes, "k"))
        XCTAssertEqual(relaunched.get(other, "k"), .int(2))
        XCTAssertEqual(relaunched.namespaces.map { $0.id }, [other.id])
        let reinstalled = relaunched.session(notes)
        reinstalled.apply([.set("k", .int(4))]) { _, _ in XCTFail("a reinstall gets a fresh session") }
        XCTAssertEqual(relaunched.get(notes, "k"), .int(4))
    }

    func testSweepKeepsInstalledOnly() {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let other = LoomStoreNamespace.widget(id: "other", publisher: .signer("bob"))
        loaded(store, notes, other, screen)
        store.apply(notes, [.set("k", .int(1))])
        store.apply(other, [.set("k", .int(1))])
        store.apply(screen, [.set("k", .int(1))])
        store.sweep(kinds: [.widget], keeping: [notes])
        spin(0.2)
        XCTAssertEqual(store.get(notes, "k"), .int(1))
        XCTAssertNil(store.get(other, "k"))
        XCTAssertEqual(store.get(screen, "k"), .int(1), "sweep only touches the kinds it was given")
    }

    func testWatchBindingFollowsTheKey() throws {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        loaded(store, notes)
        store.apply(notes, [.set("count", .int(5))])
        let source = """
        import store
        state count = 0 from store.watch("count", 0)
        state errors = []
        on bump() { store.set("count", count + 1) }
        on reset() { store.remove("count") }
        on huge() { store.set("", 1) }
        on storeError(reason, key) { errors.append(reason) }
        Text("\\(count)")
        """
        let libraries = LoomTelegramLibraries.registry().merged(with: LoomStoreLibrary.make(store.session(notes)))
        let doc = try LoomCompiler.compile(source, libraries: libraries, trust: .untrusted)
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .untrusted)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "count"), .int(5), "a loaded value arrives before the first render")
        XCTAssertTrue(runtime.handle("bump"))
        spin(1) { _ = runtime.flush(); return runtime.value(of: "count") == .int(6) }
        XCTAssertEqual(runtime.value(of: "count"), .int(6))
        store.apply(notes, [.set("count", .int(40))])
        spin(1) { _ = runtime.flush(); return runtime.value(of: "count") == .int(40) }
        XCTAssertEqual(runtime.value(of: "count"), .int(40), "a write from another document of the namespace arrives")
        XCTAssertTrue(runtime.handle("reset"))
        spin(1) { _ = runtime.flush(); return runtime.value(of: "count") == .int(0) }
        XCTAssertEqual(runtime.value(of: "count"), .int(0), "a removed key falls back to the default")
        XCTAssertTrue(runtime.handle("huge"))
        spin(1) { _ = runtime.flush(); return runtime.value(of: "errors") != .list([]) }
        XCTAssertEqual(runtime.value(of: "errors"), .list([.string("key")]))
    }

    func testWatchWaitsForALoad() throws {
        let backend = LoomStoreMemoryBackend()
        do {
            let s = LoomStore(backend: backend, configuration: LoomStoreConfiguration(preloadBytes: 0))
            loaded(s, notes)
            s.apply(notes, [.set("title", .string("Groceries"))])
            XCTAssertTrue(s.flushAndWait(timeout: 5))
        }
        let store = LoomStore(backend: backend, configuration: LoomStoreConfiguration(preloadBytes: 0))
        XCTAssertFalse(store.isLoaded(notes))
        let libraries = LoomTelegramLibraries.registry().merged(with: LoomStoreLibrary.make(store.session(notes)))
        let doc = try LoomCompiler.compile("import store\nstate title = \"\" from store.watch(\"title\")\nText(title)", libraries: libraries, trust: .untrusted)
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .untrusted)
        runtime.activateSources()
        spin(2) { _ = runtime.flush(); return runtime.value(of: "title") == .string("Groceries") }
        XCTAssertEqual(runtime.value(of: "title"), .string("Groceries"))
    }
}
