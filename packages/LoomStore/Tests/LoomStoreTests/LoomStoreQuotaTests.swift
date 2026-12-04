import Foundation
import XCTest
import LoomCore
@testable import LoomStore

final class LoomStoreQuotaTests: XCTestCase {
    private func make(_ limits: LoomStoreLimits, configuration: (inout LoomStoreConfiguration) -> Void = { _ in }, clock: FakeClock? = nil) -> LoomStore {
        var c = LoomStoreConfiguration(limits: [.widget: limits, .app: limits, .document: limits])
        configuration(&c)
        if let clock { return LoomStore(backend: LoomStoreMemoryBackend(), configuration: c, now: { clock.now }) }
        return LoomStore(backend: LoomStoreMemoryBackend(), configuration: c)
    }

    private let ns = LoomStoreNamespace.widget(id: "w", publisher: .signer("s"))

    func testByteQuota() {
        let store = make(LoomStoreLimits(maxBytes: 1000, opsBurst: 10_000))
        loaded(store, ns)
        XCTAssertNil(store.apply(ns, [.set("a", .string(String(repeating: "x", count: 900)))]))
        XCTAssertEqual(store.apply(ns, [.set("b", .string(String(repeating: "x", count: 200)))]), .quota)
        XCTAssertNil(store.get(ns, "b"))
        XCTAssertNil(store.apply(ns, [.remove("a"), .set("b", .string(String(repeating: "x", count: 200)))]), "a batch is judged by its end state")
        XCTAssertLessThanOrEqual(store.usage(ns).bytes, 1000)
    }

    func testKeyQuotaAndAllOrNothing() {
        let store = make(LoomStoreLimits(maxKeys: 3, opsBurst: 10_000))
        loaded(store, ns)
        XCTAssertNil(store.apply(ns, [.set("1", .int(1)), .set("2", .int(2))]))
        XCTAssertEqual(store.apply(ns, [.set("3", .int(3)), .set("4", .int(4))]), .keys)
        XCTAssertEqual(store.keys(ns), ["1", "2"], "a refused batch changes nothing")
        XCTAssertEqual(store.apply(ns, [.set("3", .int(3)), .set("bad\u{0}", .int(4))]), .key)
        XCTAssertEqual(store.keys(ns), ["1", "2"])
    }

    func testKeysAndValuesAreValidated() {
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
    }

    func testRateLimitRefillsOverTime() {
        let clock = FakeClock()
        let store = make(LoomStoreLimits(opsPerSecond: 10, opsBurst: 20), clock: clock)
        loaded(store, ns)
        for i in 0..<20 { XCTAssertNil(store.apply(ns, [.set("k", .int(i))])) }
        XCTAssertEqual(store.apply(ns, [.set("k", .int(99))]), .rate)
        XCTAssertEqual(store.get(ns, "k"), .int(19))
        clock.now += 1
        for i in 0..<10 { XCTAssertNil(store.apply(ns, [.set("k", .int(i))])) }
        XCTAssertEqual(store.apply(ns, [.set("k", .int(99))]), .rate)
    }

    func testUntrustedBudgetsDoNotStarveAppScreens() {
        let store = make(LoomStoreLimits(opsBurst: 10_000), configuration: {
            $0.untrustedMaxNamespaces = 3
            $0.untrustedMaxBytes = 200
            $0.untrustedOpsBurst = 10_000
        })
        let widgets = (0..<5).map { LoomStoreNamespace.widget(id: "w\($0)", publisher: .content(hash: "h\($0)", scope: "chat")) }
        widgets.forEach { loaded(store, $0) }
        XCTAssertNil(store.apply(widgets[0], [.set("a", .int(1))]))
        XCTAssertNil(store.apply(widgets[1], [.set("a", .int(1))]))
        XCTAssertNil(store.apply(widgets[2], [.set("a", .int(1))]))
        XCTAssertEqual(store.apply(widgets[3], [.set("a", .int(1))]), .account, "too many untrusted namespaces")
        XCTAssertNil(store.apply(widgets[3], [.remove("a")]), "a write that stores nothing creates no namespace")
        XCTAssertEqual(store.namespaces.count, 3)
        XCTAssertEqual(store.apply(widgets[0], [.set("b", .string(String(repeating: "x", count: 300)))]), .account, "untrusted bytes are capped together")
        let screen = LoomStoreNamespace.app(screen: "settings.archive")
        loaded(store, screen)
        XCTAssertNil(store.apply(screen, [.set("b", .string(String(repeating: "x", count: 300)))]), "app screens have their own budget")
    }

    func testAccountByteCap() {
        let store = make(LoomStoreLimits(opsBurst: 10_000), configuration: { $0.accountMaxBytes = 500 })
        let a = LoomStoreNamespace.app(screen: "a"), b = LoomStoreNamespace.app(screen: "b")
        loaded(store, a, b)
        XCTAssertNil(store.apply(a, [.set("x", .string(String(repeating: "x", count: 400)))]))
        XCTAssertEqual(store.apply(b, [.set("x", .string(String(repeating: "x", count: 200)))]), .account)
        XCTAssertNil(store.apply(a, [.set("x", .string("small"))]), "shrinking is always allowed")
        XCTAssertNil(store.apply(b, [.set("x", .string(String(repeating: "x", count: 200)))]))
    }

    func testWritesBeforeLoadAreBounded() {
        var c = LoomStoreConfiguration(limits: [.widget: LoomStoreLimits(opsBurst: 10_000)])
        c.maxPendingBatches = 2
        c.untrustedOpsBurst = 10_000
        let store = LoomStore(backend: NeverLoads(), configuration: c)
        XCTAssertNil(store.apply(ns, [.set("a", .int(1))]))
        XCTAssertNil(store.apply(ns, [.set("b", .int(1))]))
        XCTAssertEqual(store.apply(ns, [.set("c", .int(1))]), .rate)
    }
}

private final class NeverLoads: LoomStoreBackend {
    func loadRegistry(_ done: @escaping (Data?) -> Void) {}
    func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void) {}
    func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void) {}
}
