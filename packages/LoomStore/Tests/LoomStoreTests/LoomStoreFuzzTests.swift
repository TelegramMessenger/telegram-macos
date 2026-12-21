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

    func testRecordEncodingKeepsKeyValuePairsInCanonicalOrder() throws {
        let sorted = ["a", "ab", "b", "z", "é", "語", "🔑"].sorted()
        for keys in [sorted, Array(sorted.reversed()), Array(sorted.dropFirst()) + [sorted[0]], ["x"], []] {
            let values = keys.map { Value.string("value-" + $0) }
            let input = Value.record(LoomRecord(shape: .of(sorted: keys), values: values))
            let ordered = Value.record(LoomRecord(shape: .of(sorted: keys.sorted()), values: keys.sorted().map { .string("value-" + $0) }))
            let encoded = try XCTUnwrap(LoomStoreCodec.encode(input))
            XCTAssertEqual(encoded, LoomStoreCodec.encode(ordered))
            XCTAssertEqual(LoomStoreCodec.decode(encoded), ordered)
            XCTAssertNil(LoomStoreCodec.encode(input, limit: encoded.count - 1))
            XCTAssertEqual(LoomStoreCodec.encode(input, limit: encoded.count), encoded)
        }
        let duplicate = Value.record(LoomRecord(shape: .of(sorted: ["a", "a"]), values: [.int(1), .int(2)]))
        let bytes = try XCTUnwrap(LoomStoreCodec.encode(duplicate))
        XCTAssertEqual(bytes, Data([7, 2, 1, 97, 3, 2, 1, 97, 3, 4]))
        XCTAssertNil(LoomStoreCodec.decode(bytes))
    }

    func testStringAndBlobLengthsUseTheExactUTF8Bytes() throws {
        let key = "🔑" + String(repeating: "é", count: 62)
        let boundaries: [(Int, [UInt8])] = [(0, [0]), (14, [14]), (15, [15]), (16, [16]), (127, [127]),
                                             (128, [128, 1]), (16383, [255, 127]), (16384, [128, 128, 1])]
        for (size, prefix) in boundaries {
            let suffix = size == 0 ? "" : "\u{0}e\u{301}👋"
            let text = String(repeating: "x", count: size - suffix.utf8.count) + suffix
            let expected = Data([5] + prefix) + Data(text.utf8)
            let value = try XCTUnwrap(LoomStoreCodec.encode(.string(text), limit: expected.count))
            XCTAssertEqual(value, expected)
            XCTAssertNil(LoomStoreCodec.encode(.string(text), limit: expected.count - 1))
            let blob = LoomStoreCodec.encodeBlob([(key, value)])
            XCTAssertEqual(blob, Data("LST1".utf8) + Data([1, 128, 1]) + Data(key.utf8) + expected)
            let entry = try XCTUnwrap(LoomStoreCodec.decodeBlob(blob, limits: LoomStoreLimits())?[key])
            XCTAssertEqual(entry.0, .string(text))
            XCTAssertEqual(entry.1, value)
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
}
