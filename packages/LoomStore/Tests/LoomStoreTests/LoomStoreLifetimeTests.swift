import Foundation
import XCTest
import LoomCore
import LoomCompiler
@testable import LoomStore

final class LoomStoreLifetimeTests: XCTestCase {
    private let notes = LoomStoreNamespace.widget(id: "notes", publisher: .signer("alice"))
    private let screen = LoomStoreNamespace.app(screen: "settings.archive")

    private func drainMain() {
        let done = expectation(description: "main")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testMissingAssetServicePreservesLegacyNamespaceBytes() throws {
        let backend = LoomStoreMemoryBackend()
        let legacy = LoomStoreCodec.encodeBlob([("old", try XCTUnwrap(LoomStoreCodec.encode(.int(9))))])
        backend.corrupt(notes.id, with: legacy)
        let store = LoomStore(backend: backend, isolatesPersistence: true)
        let done = expectation(description: "load")
        store.prepare(notes) { done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertFalse(store.isLoaded(notes))
        XCTAssertEqual(backend.blobs[notes.id], legacy)
        XCTAssertEqual(backend.commits, 0)
    }

    func testPersistsPreloadsBatchesAndRecoversCorruptBlobs() throws {
        let backend = LoomStoreMemoryBackend()
        do {
            var config = LoomStoreConfiguration.default
            config.flushDelay = 0.08; config.untrustedFlushDelay = 0.08
            let store = LoomStore(backend: backend, configuration: config)
            loaded(store, notes, screen)
            store.apply(notes, [.set("list", .list([.string("milk"), .string("eggs")])), .set("count", .int(2))])
            for i in 0..<50 { store.apply(screen, [.set("k\(i % 5)", .int(i))]) }
            spin(1) { backend.commits > 0 }
            spin(0.25)
            XCTAssertEqual(backend.commits, 1)
        }
        let relaunched = LoomStore(backend: backend)
        spin(1) { relaunched.isLoaded(notes) && relaunched.isLoaded(screen) }
        XCTAssertTrue(relaunched.isLoaded(notes))
        XCTAssertEqual(relaunched.get(notes, "list"), .list([.string("milk"), .string("eggs")]))
        XCTAssertEqual(relaunched.get(notes, "count"), .int(2))
        XCTAssertEqual(relaunched.get(screen, "k4"), .int(49))
        let rows = try XCTUnwrap(backend.registry.flatMap { LoomStore.decodeRegistry($0, max: 10) })
        XCTAssertEqual(Set(rows.map(\.id)), [notes.id, screen.id])
        XCTAssertEqual(rows.first { $0.id == notes.id }?.keys, 2)

        let corrupt = LoomStoreMemoryBackend()
        corrupt.corrupt(notes.id, with: Data("LST1".utf8) + Data([0xff, 0xff, 0xff]))
        let recovered = LoomStore(backend: corrupt)
        loaded(recovered, notes)
        XCTAssertEqual(recovered.keys(notes), [])
        XCTAssertNil(recovered.apply(notes, [.set("k", .int(1))]))
        XCTAssertTrue(recovered.flushAndWait(timeout: 5))
        XCTAssertNotNil(LoomStoreCodec.decodeBlob(corrupt.blobs[notes.id]!, limits: LoomStoreLimits()))
    }

    func testPreloadSharesReadsWithinBudgetAndIgnoresRemovedResponses() throws {
        final class Backend: LoomStoreBackend {
            var registry: ((Data?) -> Void)?
            var requests: [[Data]] = [], replies: [([Data: Data]) -> Void] = []
            func loadRegistry(_ done: @escaping (Data?) -> Void) { registry = done }
            func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void) { requests.append(ids); replies.append(done) }
            func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void) { done() }
        }
        let backend = Backend(), namespaces = (0..<36).map { LoomStoreNamespace.app(screen: "preload.\($0)") }
        let rows = namespaces.enumerated().map { LoomStoreRow(id: $1.id, kind: $1.kind, label: $1.label, bytes: $0 + 2, keys: 1, updated: 2) }
        let store = LoomStore(backend: backend, configuration: LoomStoreConfiguration(preloadBytes: rows.dropLast().reduce(0) { $0 + $1.bytes }))
        let requested = namespaces[2], joined = namespaces[3], removed = namespaces[4], revoked = namespaces[30]
        var completed: [String] = []
        store.whenRegistryLoaded { store.remove(namespace: revoked); store.prepare(requested) { completed.append("requested") } }
        backend.registry?(LoomStore.encodeRegistry(rows))
        store.prepare(joined) { completed.append("joined") }
        store.prepare(removed) { completed.append("removed") }
        XCTAssertNil(store.apply(joined, [.set("local", .int(8))]))
        XCTAssertEqual(backend.requests.map(\.count), [1, 15, 15, 3])
        XCTAssertEqual(Set(backend.requests.flatMap { $0 }), Set(namespaces.dropLast().filter { $0 != revoked }.map(\.id)))
        XCTAssertTrue(completed.isEmpty)
        store.remove(namespace: removed)
        XCTAssertEqual(completed, ["removed"])
        let data = LoomStoreCodec.encodeBlob([("k", try XCTUnwrap(LoomStoreCodec.encode(.int(7))))])
        for (ids, reply) in zip(backend.requests, backend.replies).reversed() {
            reply(Dictionary(uniqueKeysWithValues: ids.filter { $0 != namespaces[0].id }.map { ($0, data) }))
        }
        XCTAssertEqual(completed, ["removed", "joined", "requested"])
        XCTAssertFalse(store.isLoaded(removed)); XCTAssertFalse(store.isLoaded(revoked))
        XCTAssertEqual(store.get(joined, "local"), .int(8))
        XCTAssertFalse(store.isLoaded(namespaces[35])); XCTAssertTrue(store.isLoaded(namespaces[0])); XCTAssertNil(store.get(namespaces[0], "k"))
        for ns in namespaces[1..<35] where ns != removed && ns != revoked { XCTAssertEqual(store.get(ns, "k"), .int(7)) }
    }

    func testObservationCancellationAndRemovalDoNotDeadlockOrLeakNamespaces() {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let kept = store.observe(notes, key: nil) { _ in }
        for i in 0..<100 {
            let ns = LoomStoreNamespace.app(screen: "page.\(i)")
            let a = store.observe(ns, key: "a") { _ in }, b = store.observe(ns, key: "b") { _ in }
            a.cancel(); a.cancel()
            if i == 0 { XCTAssertEqual(store.observedNamespaceCount, 2) }
            b.cancel()
        }
        XCTAssertEqual(store.observedNamespaceCount, 1)
        kept.cancel()
        XCTAssertEqual(store.observedNamespaceCount, 0)

        let cancelled = expectation(description: "nested")
        let nested = store.observe(notes, key: nil) { [other = store.observe(screen, key: "b") { _ in }] _ in withExtendedLifetime(other) {} }
        DispatchQueue.global().async { nested.cancel(); cancelled.fulfill() }
        withExtendedLifetime(store) { wait(for: [cancelled], timeout: 2) }

        let backend = DeferredStoreBackend(), deferred = LoomStore(backend: backend)
        XCTAssertNil(deferred.apply(notes, [.set("k", .int(1))]) { [w = deferred.observe(notes, key: "k") { _ in }] _, _ in withExtendedLifetime(w) {} })
        XCTAssertEqual(backend.loads, 1); XCTAssertEqual(deferred.observedNamespaceCount, 1)
        let removed = expectation(description: "removed")
        DispatchQueue.global().async { deferred.remove(namespace: self.notes); removed.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 2), .completed)
        XCTAssertEqual(deferred.observedNamespaceCount, 0)
        backend.finish()
        XCTAssertNil(deferred.get(notes, "k"))
    }

    func testUninstallAndReinstallLifecycle() throws {
        let backend = LoomStoreMemoryBackend(), other = LoomStoreNamespace.widget(id: "other", publisher: .signer("bob"))
        do {
            let store = LoomStore(backend: backend, configuration: LoomStoreConfiguration(flushDelay: 60, untrustedFlushDelay: 60))
            loaded(store, notes, other)
            let old = store.session(notes)
            old.apply([.set("old", .int(1))]) { _, _ in XCTFail() }
            store.apply(other, [.set("k", .int(2))])
            XCTAssertTrue(store.flushAndWait(timeout: 5))
            store.remove(namespace: notes)
            XCTAssertTrue(old.isRevoked); XCTAssertNil(store.get(notes, "old")); XCTAssertNil(old.get("old"))
            var refused: LoomStoreError?
            old.apply([.set("old", .int(3))]) { e, _ in refused = e }
            XCTAssertEqual(refused, .unavailable); XCTAssertNotNil(backend.blobs[notes.id])
            let replacement = store.session(notes)
            loaded(store, notes)
            XCTAssertNil(replacement.get("old")); XCTAssertEqual(replacement.usage().keys, 0)
            replacement.apply([.set("new", .int(2))]) { _, _ in XCTFail() }
            XCTAssertTrue(store.flushAndWait(timeout: 5))
        }
        let relaunched = LoomStore(backend: backend)
        loaded(relaunched, notes, other)
        XCTAssertEqual(relaunched.keys(notes), ["new"]); XCTAssertEqual(relaunched.get(notes, "new"), .int(2))
        XCTAssertEqual(relaunched.get(other, "k"), .int(2))
        relaunched.remove(namespace: notes)
        XCTAssertTrue(relaunched.flushAndWait(timeout: 5))
        XCTAssertNil(backend.blobs[notes.id])
        XCTAssertEqual(try XCTUnwrap(backend.registry.flatMap { LoomStore.decodeRegistry($0, max: 10) }).map(\.id), [other.id])
        relaunched.session(notes).apply([.set("k", .int(4))]) { _, _ in XCTFail() }
        XCTAssertEqual(relaunched.get(notes, "k"), .int(4))

        let d1 = DeferredStoreBackend(), s1 = LoomStore(backend: d1), old = s1.session(notes)
        var finished = 0
        old.prepare { finished += 1 }
        XCTAssertEqual(d1.loads, 1)
        s1.remove(namespace: notes)
        let rep = s1.session(notes)
        rep.apply([.set("new", .int(2))]) { _, _ in XCTFail() }
        XCTAssertEqual(rep.get("new"), .int(2)); XCTAssertEqual(d1.loads, 1); XCTAssertEqual(finished, 1)
        d1.finish()
        XCTAssertEqual(finished, 1); XCTAssertEqual(rep.get("new"), .int(2)); XCTAssertEqual(s1.usage(notes).keys, 1); XCTAssertNil(old.get("new"))

        let d2 = DeferredStoreBackend(), s2 = LoomStore(backend: d2)
        var calls = 0, watch: LoomStoreObservation?
        s2.prepare(notes) { let s = s2.session(self.notes); s.prepare {}; watch = s.observe(nil) { _ in calls += 1 } }
        s2.remove(namespace: notes); d2.finish(); drainMain()
        XCTAssertNotNil(watch); XCTAssertEqual(calls, 0); watch?.cancel()
    }

    func testRevokedAndCancelledWatchesReleaseHandlersAndClearOnce() {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        loaded(store, notes)
        let old = store.session(notes)
        var values: [Value?] = [], allKeys = 0, direct = 0, fresh = 0
        weak var captured: NSObject?, cancelledPayload: NSObject?
        func watch(_ target: LoomStoreSession, assign: (NSObject) -> Void, _ body: @escaping (String?) -> Void) -> LoomStoreObservation {
            let p = NSObject(); assign(p)
            return target.observe("k") { key in withExtendedLifetime(p) { body(key) } }
        }
        var watches = [watch(old, assign: { captured = $0 }) { XCTAssertEqual($0, "k"); values.append(old.get("k")) },
                       old.observe(nil) { XCTAssertNil($0); allKeys += 1 },
                       store.observe(notes, key: "k") { _ in direct += 1 }]
        XCTAssertNotNil(captured)
        old.apply([.set("k", .int(1))]) { _, _ in XCTFail() }
        drainMain()
        XCTAssertEqual(values, [.int(1)])
        let cancelled = watch(old, assign: { cancelledPayload = $0 }) { _ in XCTFail() }
        old.apply([.set("k", .int(2))]) { _, _ in XCTFail() }
        XCTAssertNotNil(cancelledPayload); cancelled.cancel(); XCTAssertNil(cancelledPayload)
        store.remove(namespace: notes)
        watches.append(old.observe(nil) { _ in XCTFail() })
        drainMain()
        XCTAssertEqual(values, [.int(1), nil]); XCTAssertNil(captured); XCTAssertEqual(allKeys, 2); XCTAssertEqual(direct, 3)
        let replacement = store.session(notes)
        replacement.prepare {}
        watches.append(replacement.observe("k") { _ in fresh += 1 })
        replacement.apply([.set("k", .int(3))]) { _, _ in XCTFail() }
        drainMain()
        XCTAssertEqual(values, [.int(1), nil]); XCTAssertEqual(allKeys, 2); XCTAssertEqual(direct, 5); XCTAssertEqual(fresh, 1)
        watches.forEach { $0.cancel() }
        XCTAssertEqual(store.observedNamespaceCount, 0)
    }

    func testWatchBindingFollowsKeyWaitsForLoadAndReleasesStoppedSessions() throws {
        let backend = LoomStoreMemoryBackend()
        let store = LoomStore(backend: backend, configuration: LoomStoreConfiguration(flushDelay: 60, untrustedFlushDelay: 60, preloadBytes: 0))
        loaded(store, notes)
        store.apply(notes, [.set("count", .int(5))])
        XCTAssertTrue(store.flushAndWait(timeout: 5))
        let cold = LoomStore(backend: backend, configuration: LoomStoreConfiguration(preloadBytes: 0))
        XCTAssertFalse(cold.isLoaded(notes))
        let waiting = try makeRuntime("import store\nstate count = 0 from store.watch(\"count\")\nText(\"\\(count)\")", session: cold.session(notes), activate: true)
        spin(2) { _ = waiting.flush(); return waiting.value(of: "count") == .int(5) }
        XCTAssertEqual(waiting.value(of: "count"), .int(5))

        let source = "import store\nstate count = 0 from store.watch(\"count\", 0)\nstate errors = []\non bump() { store.set(\"count\", count + 1) }\non reset() { store.remove(\"count\") }\non huge() { store.set(\"\", 1) }\non storeError(reason, key) { errors.append(reason) }\nText(\"\\(count)\")"
        let rt = try makeRuntime(source, session: store.session(notes), activate: true)
        _ = rt.flush()
        XCTAssertEqual(rt.value(of: "count"), .int(5))
        XCTAssertTrue(rt.handle("bump"))
        spin(1) { _ = rt.flush(); return rt.value(of: "count") == .int(6) }
        XCTAssertEqual(rt.value(of: "count"), .int(6))
        store.apply(notes, [.set("count", .int(40))])
        spin(1) { _ = rt.flush(); return rt.value(of: "count") == .int(40) }
        XCTAssertEqual(rt.value(of: "count"), .int(40))
        XCTAssertTrue(rt.handle("reset"))
        spin(1) { _ = rt.flush(); return rt.value(of: "count") == .int(0) }
        XCTAssertEqual(rt.value(of: "count"), .int(0))
        XCTAssertTrue(rt.handle("huge"))
        spin(1) { _ = rt.flush(); return rt.value(of: "errors") != .list([]) }
        XCTAssertEqual(rt.value(of: "errors"), .list([.string("key")]))

        let deferredBackend = DeferredStoreBackend(), deferred = LoomStore(backend: deferredBackend)
        let watchSource = "import store\nstate count = 0 from store.watch(\"count\", 7)\nText(\"\")"
        func open(_ session: LoomStoreSession) throws -> LoomRustSession {
            let libs = LoomStoreLibrary.make(session)
            let r = LoomRustSession(document: try LoomCompiler.compile(watchSource, libraries: libs, trust: .untrusted), libraries: libs, trust: .untrusted)
            r.activateSources()
            return r
        }
        weak var stopped: LoomStoreSession?
        do {
            let s = deferred.session(notes); stopped = s
            let r = try open(s)
            XCTAssertEqual(r.value(of: "count"), .int(0))
            r.stopSources()
        }
        XCTAssertEqual(deferredBackend.loads, 1); XCTAssertNil(stopped)
        let active = try open(deferred.session(notes))
        XCTAssertEqual(deferredBackend.loads, 1)
        deferredBackend.finish()
        spin(1) { _ = active.flush(); return active.value(of: "count") == .int(7) }
        XCTAssertEqual(active.value(of: "count"), .int(7))
        active.stopSources()
    }

    func testFlushWaitsForWritesOfNamespacesThatAreStillLoading() throws {
        let backend = LateBackend(), limits = LoomStoreLimits(maxBytes: 64)
        let store = LoomStore(backend: backend, configuration: LoomStoreConfiguration(limits: [.widget: limits], flushDelay: 60, untrustedFlushDelay: 60))
        backend.holdsLoads = false
        loaded(store, screen)
        backend.holdsLoads = true
        let session = store.session(notes), flushed = DispatchSemaphore(value: 0)
        var refused: LoomStoreError?
        store.apply(notes, [.set("big", .string(String(repeating: "a", count: 40))), .set("more", .string(String(repeating: "b", count: 40)))]) { error, _ in
            refused = error
            store.flushNow {}
            XCTAssertEqual(flushed.wait(timeout: .now() + 0.2), .timedOut, "the next batch is not saved yet")
        }
        store.apply(notes, [.set("draft", .string("keep"))])
        store.apply(screen, [.set("open", .bool(true))])
        session.flush { XCTAssertTrue($0); flushed.signal() }
        spin(2) { backend.saved.blobs[screen.id] != nil }
        XCTAssertNotNil(backend.saved.blobs[screen.id], "a slow namespace does not hold back the others")
        XCTAssertEqual(flushed.wait(timeout: .now() + 0.2), .timedOut)

        backend.finishLoads()
        XCTAssertEqual(flushed.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(refused, .quota)
        XCTAssertFalse(session.isRevoked)
        let blob = try XCTUnwrap(backend.saved.blobs[notes.id])
        XCTAssertEqual(LoomStoreCodec.decodeBlob(blob, limits: limits)?.mapValues(\.0), ["draft": .string("keep")])
    }

    func testFlushEndsWhenTheWaitingWritesAreDropped() {
        let backend = LateBackend(), store = LoomStore(backend: backend, configuration: LoomStoreConfiguration(flushDelay: 60, untrustedFlushDelay: 60))
        store.apply(notes, [.set("k", .int(1))])
        let removed = DispatchSemaphore(value: 0)
        store.flushNow { removed.signal() }
        XCTAssertEqual(removed.wait(timeout: .now() + 0.2), .timedOut)
        store.remove(namespace: notes)
        XCTAssertEqual(removed.wait(timeout: .now() + 5), .success)

        backend.saved.corrupt(screen.id, with: Data([1]))
        let unread = LoomStore(backend: backend, isolatesPersistence: true), failed = DispatchSemaphore(value: 0)
        var refused: LoomStoreError?
        unread.apply(screen, [.set("k", .int(1))]) { error, _ in refused = error }
        unread.flushNow { failed.signal() }
        XCTAssertEqual(failed.wait(timeout: .now() + 0.2), .timedOut)
        backend.finishLoads()
        XCTAssertEqual(failed.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(refused, .unavailable)
    }
}

private final class LateBackend: LoomStoreBackend {
    let saved = LoomStoreMemoryBackend()
    var holdsLoads = true
    private var replies: [() -> Void] = []

    func loadRegistry(_ done: @escaping (Data?) -> Void) { done(nil) }
    func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void) {
        let reply = { [saved] in saved.load(ids, done) }
        if holdsLoads { replies.append(reply) } else { reply() }
    }
    func finishLoads() {
        let ready = replies
        replies = []
        ready.forEach { $0() }
    }
    func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void) { saved.commit(blobs, registry: registry, done) }
}
