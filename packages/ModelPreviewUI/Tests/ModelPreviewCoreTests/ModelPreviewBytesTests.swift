import XCTest
import simd
import SceneKit
@testable import ModelPreviewCore

func packedBytes<Element>(_ values: [Element]) -> Data {
    return Data(bytes: values, count: values.count * MemoryLayout<Element>.stride)
}

func littleEndianBytes(_ value: UInt32) -> [UInt8] {
    return (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

final class ModelPreviewBytesTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ModelPreviewBytesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private struct LedgerRecord: Decodable {
        let size: Int64
        let format: String
        let digest: Data
    }

    private func pattern(_ count: Int, seed: UInt32) -> Data {
        var state = seed
        var bytes = [UInt8](repeating: 0, count: count)
        for index in 0 ..< count {
            state = state &* 1664525 &+ 1013904223
            bytes[index] = UInt8(truncatingIfNeeded: state >> 24)
        }
        return Data(bytes)
    }

    private func hex(_ data: Data) -> String {
        return data.map { String(format: "%02x", $0) }.joined()
    }

    private func littleEndianData(_ words: [UInt32]) -> Data {
        return Data(words.flatMap(littleEndianBytes))
    }

    func testQuarantineDigestsMatchKnownAnswersAcrossReadChunks() throws {
        let expected: [(size: Int, seed: UInt32, digest: String)] = [
            (1, 1, "dabd3aff769f07eb2965401eb029974ebba3407afd02b26ddb564ea5f8efae72"),
            (65_535, 65_535, "1bfbb868568f1ff4a13aa47b0eaaa4f8c73f609ddf23694b7a981b2ac64fa395"),
            (65_536, 0, "5d4f1a6339b69801191451b984c7ce0724d4c9273485faff83acabe544164ec8"),
            (65_537, 1, "58a355cefd6e6107dd805383a1c57087a8fef4f2ef9fcd6d3a9674910e8b5d3e"),
            (131_072, 0, "de15c28ffe63e7658a9a70ea3c7bd4610a6d91e907b1ad346918a30a17f25831"),
            (1_000_003, 16_963, "9e5a98144866b6fde17d6ad865f0afc3092d40698716e059fe66736ae4991b0a"),
        ]
        for entry in expected {
            let input = directory.appendingPathComponent("input-\(entry.size)")
            try pattern(entry.size, seed: entry.seed).write(to: input)
            let handle = try FileHandle(forReadingFrom: input)
            defer { handle.closeFile() }
            let ledger = directory.appendingPathComponent("ledger-\(entry.size)")
            var policy = ModelPreviewFailurePolicy(file: ledger, build: "")
            policy.record(handle.fileDescriptor, format: "obj")
            let records = try JSONDecoder().decode([LedgerRecord].self, from: Data(contentsOf: ledger))
            XCTAssertEqual(records.map(\.size), [Int64(entry.size)])
            XCTAssertEqual(records.first.map { hex($0.digest) }, entry.digest, "\(entry.size)")
            XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle.fileDescriptor, format: "obj"), "\(entry.size)")
        }
    }

    func testQuarantineSkipsAnEmptyFile() throws {
        let input = directory.appendingPathComponent("empty")
        try Data().write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { handle.closeFile() }
        let ledger = directory.appendingPathComponent("ledger")
        var policy = ModelPreviewFailurePolicy(file: ledger, build: "")
        policy.record(handle.fileDescriptor, format: "obj")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.path))
        XCTAssertFalse(policy.contains(handle.fileDescriptor, format: "obj"))
    }

    func testQuarantineLedgerLoadsOnlyWhenCompleteAndBounded() throws {
        let input = directory.appendingPathComponent("input")
        try pattern(1_000, seed: 5).write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { handle.closeFile() }
        let ledger = directory.appendingPathComponent("ledger")
        var policy = ModelPreviewFailurePolicy(file: ledger, build: "")
        policy.record(handle.fileDescriptor, format: "obj")
        let valid = try Data(contentsOf: ledger)
        var padded = valid
        padded.append(Data(repeating: 0x20, count: 65_536 - valid.count))
        let cases: [(label: String, bytes: Data, loads: Bool)] = [
            ("valid", valid, true),
            ("padded to the limit", padded, true),
            ("one byte over the limit", padded + Data([0x20]), false),
            ("empty", Data(), false),
            ("one byte", Data([0x5b]), false),
            ("half", valid.prefix(valid.count / 2), false),
            ("missing last byte", valid.prefix(valid.count - 1), false),
            ("garbage", pattern(4_096, seed: 9), false),
        ]
        for entry in cases {
            try entry.bytes.write(to: ledger)
            XCTAssertEqual(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle.fileDescriptor, format: "obj"), entry.loads, entry.label)
        }
    }

    func testGeometryBytesAreThePayloadArraysInLittleEndianOrder() throws {
        let positions: [Float] = [0, 0, 0, 1, -0.0, 2.5, -3, 4, .leastNonzeroMagnitude, 7, 8, 9]
        let normals: [Float] = [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1]
        let texcoords: [Float] = [0, 0, 1, 0, 0.5, 1, 0.25, 0.75]
        let indices: [UInt32] = [0, 1, 2, 2, 1, 3]
        let mesh = ModelPreviewPayload.Mesh(positions: positions, normals: normals, texcoords: texcoords, indices: indices, material: -1)
        let model = try ModelPreviewModel(payload: ModelPreviewPayload(meshes: [mesh], materials: [], textures: []))
        var geometries: [SCNGeometry] = []
        model.makeContentNode().enumerateHierarchy { node, _ in
            if let geometry = node.geometry {
                geometries.append(geometry)
            }
        }
        XCTAssertEqual(geometries.count, 1)
        let geometry = try XCTUnwrap(geometries.first)
        XCTAssertEqual(geometry.sources(for: .vertex).first?.data, littleEndianData(positions.map(\.bitPattern)))
        XCTAssertEqual(geometry.sources(for: .normal).first?.data, littleEndianData(normals.map(\.bitPattern)))
        XCTAssertEqual(geometry.sources(for: .texcoord).first?.data, littleEndianData(texcoords.map(\.bitPattern)))
        XCTAssertEqual(geometry.elements.first?.data, littleEndianData(indices))
        XCTAssertEqual(geometry.elements.first?.primitiveCount, 2)
        XCTAssertEqual(packedBytes(indices), littleEndianData(indices))
        XCTAssertEqual(packedBytes([UInt32]()), Data())
    }

    func testStatisticsIgnoreATrailingPartialVertexAndRejectEmptyMeshes() throws {
        let truncated = ModelPreviewPayload.Mesh(positions: [1, 2, 3, -4, 5, -6, 100, 200], normals: [], texcoords: [], indices: [], material: -1)
        let statistics = try XCTUnwrap(ModelPreviewStatistics(payload: ModelPreviewPayload(meshes: [truncated], materials: [], textures: [])))
        XCTAssertEqual(statistics.boundsMin, SIMD3<Float>(-4, 2, -6))
        XCTAssertEqual(statistics.boundsMax, SIMD3<Float>(1, 5, 3))
        XCTAssertEqual(statistics.vertexCount, 2)
        XCTAssertNil(ModelPreviewStatistics(payload: ModelPreviewPayload(meshes: [], materials: [], textures: [])))
        let tooShort = ModelPreviewPayload.Mesh(positions: [1, 2], normals: [], texcoords: [], indices: [], material: -1)
        XCTAssertNil(ModelPreviewStatistics(payload: ModelPreviewPayload(meshes: [tooShort], materials: [], textures: [])))
    }
}
