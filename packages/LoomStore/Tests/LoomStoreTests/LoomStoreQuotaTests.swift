import Foundation
import XCTest
import LoomCore
@testable import LoomStore

final class LoomStoreQuotaTests: XCTestCase {
    private func make(_ limits: LoomStoreLimits, backend: LoomStoreMemoryBackend = LoomStoreMemoryBackend(), configuration: (inout LoomStoreConfiguration) -> Void = { _ in }, clock: FakeClock? = nil) -> LoomStore {
        var c = LoomStoreConfiguration(limits: [.widget: limits, .app: limits, .document: limits])
        configuration(&c)
        return clock.map { cl in LoomStore(backend: backend, configuration: c, now: { cl.now }) } ?? LoomStore(backend: backend, configuration: c)
    }

    private let ns = LoomStoreNamespace.widget(id: "w", publisher: .signer("s"))

    func testFlushWritesOneSortedBlobFromTheFinalEncodedEntries() throws {
        let backend = LoomStoreMemoryBackend()
        let store = LoomStore(backend: backend, configuration: LoomStoreConfiguration(limits: [.app: LoomStoreLimits(opsBurst: 6000)], flushDelay: 60))
        let space = LoomStoreNamespace.app(screen: "saved.filters")
        loaded(store, space)
        let keys = (0..<498).map { "filter.\($0)" } + [String(repeating: "é", count: 128), "🎈"]
        var rows: [(String, Data)] = [], ops: [LoomStoreOp] = []
        for (i, key) in keys.reversed().enumerated() {
            let value: Value = i.isMultiple(of: 3) ? .int(i) : .string(String(repeating: "👋", count: i))
            rows.append((key, try XCTUnwrap(LoomStoreCodec.encode(value))))
            ops.append(.set(key, value))
        }
        XCTAssertNil(store.apply(space, [.set("unused", .string("remove me")), .set("filter.1", .bool(true))]))
        XCTAssertNil(store.apply(space, ops + [.remove("unused")]))
        XCTAssertTrue(store.flushAndWait(timeout: 2)); XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.blobs[space.id], LoomStoreCodec.encodeBlob(rows.sorted { $0.0 < $1.0 }))
        XCTAssertEqual(store.usage(space).bytes, rows.reduce(0) { $0 + $1.0.utf8.count + $1.1.count })
        XCTAssertNil(store.apply(space, [.clear]))
        XCTAssertTrue(store.flushAndWait(timeout: 2)); XCTAssertNil(backend.blobs[space.id])
    }

    func testFlushKeepsRegistryAndBlobsTogetherAcrossOverlappingWritesAndRemoval() throws {
        final class Backend: LoomStoreBackend {
            var snapshots: [([Data: Data?], Data)] = [], acknowledge: (() -> Void)?
            let started = DispatchSemaphore(value: 0)
            func loadRegistry(_ done: @escaping (Data?) -> Void) { done(nil) }
            func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void) { done([:]) }
            func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void) {
                snapshots.append((blobs, registry)); acknowledge = done; started.signal()
            }
        }
        let backend = Backend(), store = LoomStore(backend: backend, configuration: LoomStoreConfiguration(flushDelay: 60))
        let a = LoomStoreNamespace.app(screen: "saved.a"), b = LoomStoreNamespace.app(screen: "saved.b")
        loaded(store, a, b)
        XCTAssertNil(store.apply(a, [.set("key", .int(1))]))
        XCTAssertNil(store.apply(b, [.set("other", .int(2))]))
        let first = DispatchSemaphore(value: 0), second = DispatchSemaphore(value: 0)
        store.flushNow { first.signal() }
        guard backend.started.wait(timeout: .now() + 3) == .success else { return XCTFail() }
        XCTAssertNil(store.apply(a, [.set("key", .int(3)), .set("new", .bool(true))]))
        store.remove(namespace: b)
        store.flushNow { second.signal() }
        XCTAssertEqual(store.get(a, "key"), .int(3))
        try XCTUnwrap(backend.acknowledge)()
        guard backend.started.wait(timeout: .now() + 3) == .success else { return XCTFail() }
        XCTAssertEqual(first.wait(timeout: .now()), .timedOut); XCTAssertEqual(second.wait(timeout: .now()), .timedOut)
        try XCTUnwrap(backend.acknowledge)()
        XCTAssertEqual(first.wait(timeout: .now() + 3), .success); XCTAssertEqual(second.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(backend.snapshots.count, 2)
        for (i, (blobs, registry)) in backend.snapshots.enumerated() {
            let rows = try XCTUnwrap(LoomStore.decodeRegistry(registry, max: 2))
            XCTAssertEqual(rows.count, i == 0 ? 2 : 1)
            XCTAssertEqual(rows.first { $0.id == a.id }?.keys, i + 1)
            XCTAssertTrue(blobs.keys.contains(b.id)); XCTAssertEqual(blobs[b.id] != .some(nil), i == 0)
            let entries = try XCTUnwrap(LoomStoreCodec.decodeBlob(try XCTUnwrap(blobs[a.id] ?? nil), limits: LoomStoreLimits()))
            XCTAssertEqual(entries.count, i + 1)
            XCTAssertEqual(entries["key"]?.0, .int(i == 0 ? 1 : 3))
            XCTAssertEqual(entries["new"]?.0, i == 0 ? nil : .bool(true))
        }
    }

    func testLargeNamespaceEditsAreAtomicAndNotifyOnlyAffectedKeys() {
        let backend = LoomStoreMemoryBackend()
        let store = LoomStore(backend: backend, configuration: LoomStoreConfiguration(limits: [.widget: LoomStoreLimits(opsBurst: 6000)], untrustedOpsBurst: 6000, untrustedFlushDelay: 60))
        loaded(store, ns)
        XCTAssertNil(store.apply(ns, (0..<5000).map { .set("key\($0)", .int($0)) }))
        let before = store.usage(ns)
        var changes: [String] = []
        let watched = ["key0", "key1", "key4999"].map { key in store.observe(ns, key: key) { _ in changes.append(key) } }
        defer { watched.forEach { $0.cancel() } }
        XCTAssertEqual(store.apply(ns, [.set("key0", .int(-1)), .set("extra", .int(1))]), .keys)
        XCTAssertEqual(store.usage(ns), before); XCTAssertEqual(store.get(ns, "key0"), .int(0))
        XCTAssertNil(store.apply(ns, [.remove("key0"), .set("key0", .int(11)), .remove("key1"), .set("next", .int(2))]))
        spin(1) { changes.count >= 2 }
        XCTAssertEqual(changes.sorted(), ["key0", "key1"])
        XCTAssertEqual(store.get(ns, "key4999"), .int(4999)); XCTAssertEqual(store.usage(ns), before)
        XCTAssertTrue(store.flushAndWait(timeout: 2)); XCTAssertEqual(backend.commits, 1)
        changes.removeAll()
        XCTAssertNil(store.apply(ns, [.set("discard", .int(1)), .clear, .set("keep", .int(2))]))
        spin(1) { changes.count >= 3 }
        XCTAssertEqual(changes.sorted(), ["key0", "key1", "key4999"])
        XCTAssertEqual(store.keys(ns), ["keep"]); XCTAssertEqual(store.usage(ns).keys, 1)
    }

    func testCollapsedBatchesAndEquivalentKeySpellingsAccountBytesAccurately() throws {
        let store = make(LoomStoreLimits(maxKeys: 1, opsPerSecond: 0, opsBurst: 9), clock: FakeClock())
        loaded(store, ns)
        XCTAssertNil(store.apply(ns, [.set("old", .int(1))]))
        var invalidKeys: [String] = []
        XCTAssertEqual(store.apply(ns, [.clear, .set("bad", .double(.nan)), .clear, .set("bad", .int(0))]) { _, key in invalidKeys.append(key ?? "") }, .value)
        XCTAssertEqual(invalidKeys, ["bad"]); XCTAssertEqual(store.get(ns, "old"), .int(1))
        let key = "e\u{301}"
        XCTAssertNil(store.apply(ns, [.set("é", .int(0)), .clear, .set("ignored", .int(1)), .clear, .remove(key), .set("é", .int(2)), .remove("é"), .set(key, .int(3))]))
        XCTAssertEqual(store.keys(ns).map { Array($0.utf8) }, [Array(key.utf8)])
        XCTAssertEqual(store.usage(ns).bytes, key.utf8.count + (try XCTUnwrap(LoomStoreCodec.encode(.int(3)))).count)
        XCTAssertEqual(store.apply(ns, [.remove(key)]), .rate); XCTAssertEqual(store.get(ns, "é"), .int(3))

        let size = try XCTUnwrap(LoomStoreCodec.encode(.int(1))).count
        for (original, alternate) in [("é", key), (key, "é")] {
            let backend = LoomStoreMemoryBackend(), s = LoomStore(backend: backend)
            loaded(s, ns)
            XCTAssertNil(s.apply(ns, [.set(original, .int(1))]))
            XCTAssertNil(s.apply(ns, [.set(alternate, .int(2))]))
            XCTAssertEqual(s.usage(ns).bytes, original.utf8.count + size); XCTAssertEqual(s.get(ns, original), .int(2))
            XCTAssertNil(s.apply(ns, [.remove(alternate)]))
            XCTAssertEqual(s.usage(ns).bytes, 0); XCTAssertTrue(s.flushAndWait(timeout: 2))
            XCTAssertEqual(LoomStore.decodeRegistry(try XCTUnwrap(backend.registry), max: 1)?.first?.bytes, 0)
        }
    }

    func testByteKeyAndAccountQuotasEnforceAllOrNothing() {
        let byteStore = make(LoomStoreLimits(maxBytes: 1000, opsBurst: 10_000))
        loaded(byteStore, ns)
        XCTAssertNil(byteStore.apply(ns, [.set("a", .string(String(repeating: "x", count: 900)))]))
        XCTAssertEqual(byteStore.apply(ns, [.set("b", .string(String(repeating: "x", count: 200)))]), .quota)
        XCTAssertNil(byteStore.get(ns, "b"))
        XCTAssertNil(byteStore.apply(ns, [.remove("a"), .set("b", .string(String(repeating: "x", count: 200)))]))
        XCTAssertLessThanOrEqual(byteStore.usage(ns).bytes, 1000)

        let keyStore = make(LoomStoreLimits(maxKeys: 3, opsBurst: 10_000))
        loaded(keyStore, ns)
        XCTAssertNil(keyStore.apply(ns, [.set("1", .int(1)), .set("2", .int(2))]))
        XCTAssertEqual(keyStore.apply(ns, [.set("3", .int(3)), .set("4", .int(4))]), .keys)
        XCTAssertEqual(keyStore.keys(ns), ["1", "2"])
        XCTAssertEqual(keyStore.apply(ns, [.set("3", .int(3)), .set("bad\u{0}", .int(4))]), .key)
        XCTAssertEqual(keyStore.keys(ns), ["1", "2"])

        let accountStore = make(LoomStoreLimits(opsBurst: 10_000), configuration: { $0.accountMaxBytes = 500 })
        let a = LoomStoreNamespace.app(screen: "a"), b = LoomStoreNamespace.app(screen: "b")
        loaded(accountStore, a, b)
        XCTAssertNil(accountStore.apply(a, [.set("x", .string(String(repeating: "x", count: 400)))]))
        XCTAssertEqual(accountStore.apply(b, [.set("x", .string(String(repeating: "x", count: 200)))]), .account)
        XCTAssertNil(accountStore.apply(a, [.set("x", .string("small"))]))
        XCTAssertNil(accountStore.apply(b, [.set("x", .string(String(repeating: "x", count: 200)))]))
    }

    func testCanonicalCodecPreservesMarkersRejectsBadUTF8AndDropsExcessCapacity() throws {
        for text in ["\u{feff}", "\u{feff}hello", "\u{feff}\u{feff}🌿", "a\u{feff}b"] {
            XCTAssertEqual(LoomStoreCodec.decode(try XCTUnwrap(LoomStoreCodec.encode(.string(text)))), .string(text))
        }
        XCTAssertNil(LoomStoreCodec.decode(Data([5, 2, 0xc0, 0x80])))
        XCTAssertNil(LoomStoreCodec.decode(Data([5, 4, 0xef, 0xbb, 0xbf, 0xff])))

        let store = make(LoomStoreLimits())
        loaded(store, ns)
        var items: [Value] = [.int(1)]; items.reserveCapacity(10000)
        let record = LoomRecord(shape: .of(sorted: ["x"]), values: items), space = store.session(ns)
        space.apply([.set("list", .list(items)), .set("record", .record(record))]) { _, _ in XCTFail() }
        guard case let .list(stored)? = space.get("list"), case let .record(saved)? = space.get("record") else { return XCTFail() }
        XCTAssertEqual(stored, items); XCTAssertEqual(saved, record)
        XCTAssertLessThan(stored.capacity, 100); XCTAssertLessThan(saved.values.capacity, 100)

        let row = LoomRecord(["id": .int(7), "text": .string("\u{feff}hello")])
        let unsorted = Value.record(LoomRecord(shape: .of(sorted: ["z", "a"]), values: [.int(1), .int(2)]))
        XCTAssertNil(store.apply(ns, [.set("rows", .list(Array(repeating: .record(row), count: 50))),
                                      .set("mixed", .record(["detail": .list([.spans(LoomParsedSpans(plain: "styled"))])])),
                                      .set("ordered", .list([unsorted]))]))
        guard case let .list(rows)? = space.get("rows") else { return XCTFail() }
        XCTAssertEqual(rows.filter { if case let .record(r) = $0 { return row.sameStorage(as: r) }; return false }.count, 50)
        XCTAssertEqual(space.get("mixed"), .record(["detail": .list([.string("styled")])]))
        guard case let .list(ordered)? = space.get("ordered"), case let .record(ord)? = ordered.first else { return XCTFail() }
        XCTAssertEqual(ord.keys, ["a", "z"]); XCTAssertEqual(ord.values, [.int(2), .int(1)])
    }

    func testLocalBatchesNotifyEachAffectedObserverOnce() {
        let store = make(LoomStoreLimits())
        loaded(store, ns)
        let space = store.session(ns)
        var changes: [String] = []
        let tokens = ["é", "removed", "other", nil].map { key in space.observe(key) { changes.append($0 ?? "all") } }
        defer { tokens.forEach { $0.cancel() } }
        space.apply([.set("é", .int(1)), .set("e\u{301}", .int(2)), .remove("removed")]) { _, _ in XCTFail() }
        spin(1) { changes.count >= 3 }; XCTAssertEqual(changes.sorted(), ["all", "removed", "é"])
        changes.removeAll()
        space.apply([.remove("é"), .clear, .set("new", .int(3))]) { _, _ in XCTFail() }
        spin(1) { changes.count >= 4 }; XCTAssertEqual(changes.sorted(), ["all", "other", "removed", "é"])
    }

    func testLocalValuesMatchTheirCanonicalBytes() throws {
        let backend = LoomStoreMemoryBackend(), store = LoomStore(backend: backend)
        loaded(store, ns)
        let span = Value.spans(LoomParsedSpans(plain: "styled"))
        let values: [Value] = [
            .null, .bool(false), .bool(true), .int(Int.min), .int(Int.max),
            .double(-0.0), .double(.greatestFiniteMagnitude), .double(.leastNonzeroMagnitude),
            .string(""), .string("\u{feff}e\u{301}\u{0}🔑"), .string(String(repeating: "語", count: 8192)),
            span, .list([span, .bool(true)]), .record(["k": span]),
        ]
        XCTAssertNil(store.apply(ns, values.enumerated().map { .set(String($0.offset), $0.element) }))
        XCTAssertTrue(store.flushAndWait(timeout: 2))
        let reloaded = LoomStore(backend: backend)
        loaded(reloaded, ns)
        for (i, value) in values.enumerated() {
            let key = String(i), data = try XCTUnwrap(LoomStoreCodec.encode(value)), expected = try XCTUnwrap(LoomStoreCodec.decode(data))
            for result in [store.get(ns, key), reloaded.get(ns, key)] {
                XCTAssertEqual(result, expected); XCTAssertEqual(result.flatMap { LoomStoreCodec.encode($0) }, data)
            }
        }
    }

    func testKeysAndValuesAreValidatedBeforeMutatingStore() {
        let store = make(LoomStoreLimits(opsBurst: 10_000))
        loaded(store, ns)
        for key in ["", String(repeating: "k", count: 257), "a\nb", "\u{202e}x", "\u{e000}"] {
            XCTAssertEqual(store.apply(ns, [.set(key, .int(1))]), .key, key.debugDescription)
        }
        XCTAssertNil(store.apply(ns, [.set(String(repeating: "k", count: 256), .int(1))]))
        XCTAssertNil(store.apply(ns, [.set("ключ 🔑", .int(1))]))
        XCTAssertEqual(store.apply(ns, [.set("nan", .double(.nan))]), .value)
        XCTAssertEqual(store.apply(ns, [.set("inf", .list([.double(.infinity)]))]), .value)
        var deep = Value.int(0)
        for _ in 0..<40 { deep = .list([deep]) }
        XCTAssertEqual(store.apply(ns, [.set("deep", deep)]), .value)
        XCTAssertNil(store.apply(ns, [.set("record", .record(LoomRecord(["b": .int(2), "a": .list([.bool(true), .null, .double(1.5)])])))]))
        XCTAssertEqual(store.get(ns, "record"), .record(LoomRecord(["a": .list([.bool(true), .null, .double(1.5)]), "b": .int(2)])))

        let tight = make(LoomStoreLimits(maxBytes: 64))
        loaded(tight, ns)
        let mirror = tight.session(ns), original = Value.string(String(repeating: "x", count: 61))
        var failures = 0
        mirror.apply([.set("k", original)]) { _, _ in XCTFail() }
        XCTAssertEqual(mirror.usage().bytes, 64)
        for value in [Value.double(.infinity), .double(.nan), .string(String(repeating: "z", count: 62))] {
            mirror.apply([.set("k", value)]) { _, key in XCTAssertEqual(key, "k"); failures += 1 }
        }
        XCTAssertEqual(failures, 3); XCTAssertEqual(mirror.get("k"), original); XCTAssertEqual(mirror.usage().bytes, 64)
    }

    func testRateLimitRefillsAndUntrustedBudgetsDoNotStarveAppScreens() throws {
        let clock = FakeClock(), limited = make(LoomStoreLimits(opsPerSecond: 10, opsBurst: 20), clock: clock)
        loaded(limited, ns)
        for i in 0..<20 { XCTAssertNil(limited.apply(ns, [.set("k", .int(i))])) }
        XCTAssertEqual(limited.apply(ns, [.set("k", .int(99))]), .rate); XCTAssertEqual(limited.get(ns, "k"), .int(19))
        clock.now += 1
        for i in 0..<10 { XCTAssertNil(limited.apply(ns, [.set("k", .int(i))])) }
        XCTAssertEqual(limited.apply(ns, [.set("k", .int(99))]), .rate)

        let backend = LoomStoreMemoryBackend()
        let store = make(LoomStoreLimits(opsBurst: 10_000), backend: backend, configuration: {
            $0.untrustedMaxNamespaces = 3; $0.untrustedMaxBytes = 200; $0.untrustedOpsBurst = 10_000
        })
        let widgets = (0..<5).map { LoomStoreNamespace.widget(id: "w\($0)", publisher: .content(hash: "h\($0)", scope: "chat")) }
        widgets.forEach { loaded(store, $0) }
        for i in 0..<3 { XCTAssertNil(store.apply(widgets[i], [.set("a", .int(1))])) }
        XCTAssertEqual(store.apply(widgets[3], [.set("a", .int(1))]), .account)
        XCTAssertNil(store.apply(widgets[3], [.remove("a")]))
        XCTAssertTrue(store.flushAndWait(timeout: 2))
        XCTAssertEqual(LoomStore.decodeRegistry(try XCTUnwrap(backend.registry), max: 10)?.count, 3)
        XCTAssertEqual(store.apply(widgets[0], [.set("b", .string(String(repeating: "x", count: 300)))]), .account)
        let screen = LoomStoreNamespace.app(screen: "settings.archive")
        loaded(store, screen)
        XCTAssertNil(store.apply(screen, [.set("b", .string(String(repeating: "x", count: 300)))]))
    }

    func testPendingWritesBeforeLoadEnforceRateBoundsAndRevocation() {
        for burst in [1.0, 5.0] {
            var charges = 0, failures: [LoomStoreError] = []
            let config = LoomStoreConfiguration(limits: [.widget: LoomStoreLimits(opsBurst: burst)], untrustedOpsBurst: 1)
            let store = LoomStore(backend: LoomStoreMemoryBackend(), configuration: config, now: { charges += 1; return 0 })
            XCTAssertNil(store.apply(ns, [.set("key", .int(1))]) { e, _ in failures.append(e) })
            XCTAssertEqual(charges, 1); XCTAssertEqual(failures, []); XCTAssertEqual(store.get(ns, "key"), .int(1))
            XCTAssertEqual(store.apply(ns, [.set("key", .int(2))]), .rate); XCTAssertEqual(store.get(ns, "key"), .int(1))
        }
        let backend = DeferredStoreBackend()
        let revoking = LoomStore(backend: backend, configuration: LoomStoreConfiguration(limits: [.widget: LoomStoreLimits(maxKeys: 1)]))
        let session = revoking.session(ns)
        var failures: [LoomStoreError] = []
        session.apply([.set("a", .int(1)), .set("b", .int(2))]) { e, _ in failures.append(e); revoking.remove(namespace: self.ns) }
        session.apply([.set("old", .int(3))]) { e, _ in failures.append(e) }
        XCTAssertEqual(backend.loads, 1); backend.finish(); XCTAssertEqual(backend.loads, 1)
        XCTAssertEqual(failures, [.keys, .unavailable]); XCTAssertEqual(revoking.usage(ns).keys, 0); XCTAssertNil(revoking.get(ns, "old"))

        var c = LoomStoreConfiguration(limits: [.widget: LoomStoreLimits(opsBurst: 10_000)])
        c.maxPendingBatches = 2; c.untrustedOpsBurst = 10_000
        let stalled = LoomStore(backend: DeferredStoreBackend(holdRegistry: true), configuration: c)
        XCTAssertNil(stalled.apply(ns, [.set("a", .int(1))]))
        XCTAssertNil(stalled.apply(ns, [.set("b", .int(1))]))
        XCTAssertEqual(stalled.apply(ns, [.set("c", .int(1))]), .rate)
    }
}
