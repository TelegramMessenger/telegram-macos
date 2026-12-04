import Foundation
import XCTest
import LoomCore
@testable import LoomStore

private struct Rng {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(1, n))) }
}

final class LoomStoreFuzzTests: XCTestCase {
    private func string(_ r: inout Rng) -> String {
        let pool: [Unicode.Scalar] = ["a", "z", "0", " ", "/", ".", "\u{0}", "\u{7}", "\u{202e}", "é", "\u{301}", "🔑", "\u{e000}", "\u{fffd}", "\n"]
        var s = String.UnicodeScalarView()
        for _ in 0..<r.int(12) { s.append(pool[r.int(pool.count)]) }
        return String(s)
    }

    private func value(_ r: inout Rng, depth: Int) -> Value {
        switch r.int(depth > 20 ? 6 : 9) {
        case 0: return .null
        case 1: return .bool(r.int(2) == 0)
        case 2: return .int(Int(bitPattern: UInt(r.next())))
        case 3: return .double([0, -0.0, 1.5, .nan, .infinity, -.infinity, Double.greatestFiniteMagnitude, Double(bitPattern: r.next())][r.int(8)])
        case 4, 5: return .string(string(&r))
        case 6: return .list((0..<r.int(4)).map { _ in value(&r, depth: depth + 1) })
        default:
            var d: [String: Value] = [:]
            for _ in 0..<r.int(4) { d[string(&r)] = value(&r, depth: depth + 1) }
            return .record(LoomRecord(d))
        }
    }

    func testValuesRoundTripOrAreRefused() {
        var r = Rng(state: 42)
        var accepted = 0
        for _ in 0..<5000 {
            let v = value(&r, depth: 0)
            guard let data = LoomStoreCodec.encode(v) else { continue }
            accepted += 1
            guard let back = LoomStoreCodec.decode(data) else { return XCTFail("an encoded value decodes") }
            XCTAssertEqual(LoomStoreCodec.encode(back), data, "the encoding is canonical")
        }
        XCTAssertGreaterThan(accepted, 1000)
    }

    func testRandomBytesNeverCrashTheDecoders() {
        var r = Rng(state: 7)
        let seeds: [Data] = [
            LoomStoreCodec.encode(.list([.string("apply"), .list([.list([.string("set"), .string("k"), .record(LoomRecord(["a": .int(1)]))])])]))!,
            LoomStoreCodec.encodeBlob([("a", LoomStoreCodec.encode(.int(1))!), ("b", LoomStoreCodec.encode(.list([.string("x")]))!)]),
            LoomStore.encodeRegistry([LoomStoreRow(id: Data(count: 32), kind: .widget, label: "w", bytes: 3, keys: 1, updated: 0)]),
        ]
        for i in 0..<20_000 {
            var data: Data
            if i % 2 == 0 {
                data = Data((0..<r.int(64)).map { _ in UInt8(truncatingIfNeeded: r.next()) })
            } else {
                data = seeds[r.int(seeds.count)]
                for _ in 0..<(1 + r.int(4)) where !data.isEmpty {
                    switch r.int(3) {
                    case 0: data[r.int(data.count)] = UInt8(truncatingIfNeeded: r.next())
                    case 1: data.remove(at: r.int(data.count))
                    default: data.insert(UInt8(truncatingIfNeeded: r.next()), at: r.int(data.count))
                    }
                }
            }
            if let v = LoomStoreCodec.decode(data) { XCTAssertNotNil(LoomStoreCodec.encode(v)) }
            if let blob = LoomStoreCodec.decodeBlob(data, limits: LoomStoreLimits()) {
                XCTAssertTrue(blob.keys.allSatisfy { LoomStoreKey.isValid($0) })
            }
            _ = LoomStore.decodeRegistry(data, max: 100)
        }
    }

    func testHostileLengthsAreBounded() {
        var huge = Data([6])
        huge.append(contentsOf: [0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x7f])
        XCTAssertNil(LoomStoreCodec.decode(huge))
        var deep = Data()
        for _ in 0..<100 { deep.append(contentsOf: [6, 1]) }
        deep.append(0)
        XCTAssertNil(LoomStoreCodec.decode(deep))
        XCTAssertNil(LoomStoreCodec.decode(Data([5, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01])))
        XCTAssertNil(LoomStoreCodec.decode(Data([7, 2, 1, 0x62, 0, 1, 0x61, 0])), "record keys must be sorted")
    }

    func testRandomBrokerTrafficKeepsInvariants() {
        var c = LoomStoreConfiguration(limits: [.widget: LoomStoreLimits(maxBytes: 4096, maxKeys: 32, opsBurst: 1e9)])
        c.xpcRequestsBurst = 1e9
        c.xpcMaxProtocolErrors = Int.max
        c.untrustedOpsBurst = 1e9
        let store = LoomStore(backend: LoomStoreMemoryBackend(), configuration: c)
        let ns = LoomStoreNamespace.widget(id: "fuzz", publisher: .signer("x"))
        let other = LoomStoreNamespace.widget(id: "other", publisher: .signer("y"))
        loaded(store, ns, other)
        store.apply(other, [.set("keep", .int(1))])
        let session = LoomStoreBroker(store: store).session(ns)
        var r = Rng(state: 99)
        for _ in 0..<3000 {
            var ops: [LoomStoreOp] = []
            for _ in 0..<(1 + r.int(4)) {
                switch r.int(5) {
                case 0: ops.append(.remove(string(&r)))
                case 1 where r.int(10) == 0: ops.append(.clear)
                default: ops.append(.set(string(&r), value(&r, depth: 0)))
                }
            }
            guard var request = LoomStoreWire.apply(ops) else { continue }
            if r.int(4) == 0, !request.isEmpty { request[r.int(request.count)] = UInt8(truncatingIfNeeded: r.next()) }
            var replied = false
            session.handle(request) { _ in replied = true }
            XCTAssertTrue(replied)
            let usage = store.usage(ns)
            XCTAssertLessThanOrEqual(usage.bytes, 4096)
            XCTAssertLessThanOrEqual(usage.keys, 32)
        }
        XCTAssertEqual(store.keys(other), ["keep"])
        XCTAssertTrue(store.keys(ns).allSatisfy { LoomStoreKey.isValid($0) })
    }
}
