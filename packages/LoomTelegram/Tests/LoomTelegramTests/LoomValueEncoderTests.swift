#if os(macOS) && LOOM_PORTABLE
import Foundation
#else
import LoomAssetClient
import LoomAssetWire
#endif
import LoomCore
import LoomTelegram
import XCTest

final class LoomValueEncoderTests: XCTestCase {
    private struct Model: Codable, Equatable {
        enum State: String, Codable { case ready }
        let state: State
        let nested: [String: [Int?]]
        let omitted: String?
        let empty: [String]
        let double: Double
        let flag: Bool

        enum CodingKeys: String, CodingKey {
            case state = "status"
            case nested, omitted, empty, double, flag
        }
    }

    func testSynthesizedRecordMatchesHandBuiltRecordAndRoundTrips() throws {
        let model = Model(state: .ready, nested: ["β": [Int.min, nil], "alpha": [Int.max]], omitted: nil, empty: [], double: 1.0, flag: false)
        let value = try LoomValueEncoder.encode(model)
        let expected: Value = .record([
            "status": "ready",
            "nested": .record(["β": .list([.int(Int.min), .null]), "alpha": .list([.int(Int.max)])]),
            "empty": .list([]),
            "double": .double(1.0),
            "flag": false,
        ])
        XCTAssertEqual(value, expected)
        guard case let .record(record) = value else { return XCTFail("Expected a record") }
        XCTAssertEqual(record.keys, ["double", "empty", "flag", "nested", "status"])
        guard case let .record(nested) = record["nested"] else { return XCTFail("Expected a nested record") }
        XCTAssertEqual(nested.keys, ["alpha", "β"])
        #if os(macOS) && LOOM_PORTABLE
        let data = try JSONSerialization.data(withJSONObject: XCTUnwrap(LoomJSON.boundedObject(value)))
        XCTAssertEqual(try JSONDecoder().decode(Model.self, from: data), model)
        #else
        let encoded = try XCTUnwrap(LoomAssetValue(value, limits: .pluginMetadata))
        XCTAssertEqual(try LoomAssetMetadataDecoder.decode(Model.self, from: encoded), model)
        #endif
    }

    func testScalarKindsAndEmptyContainers() throws {
        func assertEncoding<T: Encodable>(_ input: T, _ expected: Value, line: UInt = #line) throws {
            XCTAssertEqual(try LoomValueEncoder.encode(input), expected, line: line)
        }
        try assertEncoding(true, .bool(true))
        try assertEncoding("👋\n", .string("👋\n"))
        try assertEncoding(Optional<String>.none, .null)
        try assertEncoding(Float(0.1), .double(Double(Float(0.1))))
        try assertEncoding(-Double.infinity, .double(-Double.infinity))
        try assertEncoding(Int8.min, .int(Int(Int8.min)))
        try assertEncoding(Int16.min, .int(Int(Int16.min)))
        try assertEncoding(Int32.min, .int(Int(Int32.min)))
        try assertEncoding(Int64.max, .int(Int.max))
        try assertEncoding(UInt8.max, .int(Int(UInt8.max)))
        try assertEncoding(UInt16.max, .int(Int(UInt16.max)))
        try assertEncoding(UInt32.max, .int(Int(UInt32.max)))
        try assertEncoding(UInt64(Int.max), .int(Int.max))
        try assertEncoding(UInt(0), .int(0))
        try assertEncoding([String: Int](), .record([:]))
        try assertEncoding([Int](), .list([]))
        try assertEncoding([9: "nine", 2: "two"], .record(["9": "nine", "2": "two"]))
    }

    private struct Custom: Encodable {
        enum Key: String, CodingKey { case list, explicitNil, namedSuper, empty }

        func encode(to encoder: any Encoder) throws {
            var record = encoder.container(keyedBy: Key.self)
            try record.encodeNil(forKey: .explicitNil)
            _ = record.nestedContainer(keyedBy: Key.self, forKey: .empty)
            var list = record.nestedUnkeyedContainer(forKey: .list)
            try list.encodeNil()
            var nested = list.nestedContainer(keyedBy: Key.self)
            try nested.encode(true, forKey: .namedSuper)
            var innerList = list.nestedUnkeyedContainer()
            try innerList.encode("text")
            var item = list.superEncoder().singleValueContainer()
            try item.encode(Int16(7))
            XCTAssertEqual(list.count, 4)
            var defaultSuper = record.superEncoder().singleValueContainer()
            try defaultSuper.encode("ancestor")
            var namedSuper = record.superEncoder(forKey: .namedSuper).singleValueContainer()
            try namedSuper.encode(4.0)
        }
    }

    func testCustomContainersAndExplicitNulls() throws {
        XCTAssertEqual(try LoomValueEncoder.encode(Custom()), .record([
            "empty": .record([:]),
            "explicitNil": .null,
            "list": .list([.null, .record(["namedSuper": true]), .list(["text"]), .int(7)]),
            "namedSuper": .double(4),
            "super": "ancestor",
        ]))
    }

    func testOverflowReportsPath() {
        XCTAssertThrowsError(try LoomValueEncoder.encode(["outer": [UInt64.max]])) { error in
            guard case let EncodingError.invalidValue(_, context) = error else { return XCTFail("Unexpected error \(error)") }
            XCTAssertEqual(context.codingPath.first?.stringValue, "outer")
            XCTAssertEqual(context.codingPath.last?.intValue, 0)
        }
    }
}
