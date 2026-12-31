import XCTest
import PlatformServices
@testable import ModelPreviewCore

func packedBytes<Element>(_ values: [Element]) -> Data {
    return Data(bytes: values, count: values.count * MemoryLayout<Element>.stride)
}

func littleEndianBytes(_ value: UInt32) -> [UInt8] {
    return (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

func modelBytes(_ meshes: [(positions: [Float], normals: [Float], texcoords: [Float], indices: [UInt32])]) -> Data {
    meshes.reduce(packedBytes([0x334D_4754, 1, 0, 0, UInt32(meshes.count)] as [UInt32])) { bytes, mesh in
        let flags: UInt32 = (mesh.normals.isEmpty ? 0 : 1) | (mesh.texcoords.isEmpty ? 0 : 2)
        return bytes + packedBytes([UInt32(mesh.positions.count / 3), UInt32(mesh.indices.count / 3), flags, .max])
            + packedBytes(mesh.positions + mesh.normals + mesh.texcoords) + packedBytes(mesh.indices)
    }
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
            let policy = ModelPreviewFailurePolicy(file: ledger, build: "")
            policy.record(handle, format: "obj")
            XCTAssertEqual(ModelPreviewFailurePolicy.digest(handle, size: Int64(entry.size)).map(hex), entry.digest, "\(entry.size)")
            XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle, format: "obj"), "\(entry.size)")
        }
    }

    func testQuarantineSkipsAnEmptyFile() throws {
        let input = directory.appendingPathComponent("empty")
        try Data().write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { handle.closeFile() }
        let ledger = directory.appendingPathComponent("ledger")
        let policy = ModelPreviewFailurePolicy(file: ledger, build: "")
        policy.record(handle, format: "obj")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.path))
        XCTAssertFalse(policy.contains(handle, format: "obj"))
    }

    func testQuarantineLedgerLoadsOnlyWhenCompleteAndBounded() throws {
        let input = directory.appendingPathComponent("input")
        try pattern(1_000, seed: 5).write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { handle.closeFile() }
        let ledger = directory.appendingPathComponent("ledger")
        let policy = ModelPreviewFailurePolicy(file: ledger, build: "")
        policy.record(handle, format: "obj")
        let valid = try Data(contentsOf: ledger)
        var padded = valid
        padded.append(Data(repeating: 0x20, count: 513 * 32 - valid.count))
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
            XCTAssertEqual(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle, format: "obj"), entry.loads, entry.label)
        }
    }

    func testGeometryAndSnapshotDelegation() throws {
        let positions: [Float] = [0, 0, 0, 1, -0.0, 2.5, -3, 4, .leastNonzeroMagnitude, 7, 8, 9]
        let normals: [Float] = [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1]
        let texcoords: [Float] = [0, 0, 1, 0, 0.5, 1, 0.25, 0.75]
        let indices: [UInt32] = [0, 1, 2, 2, 1, 3]
        let data = modelBytes([(positions, normals, texcoords, indices)])
        let preview = Preview()
        let model = try ModelPreviewModel(data: data, preview: preview)
        XCTAssertEqual(preview.data, data)
        XCTAssertEqual(packedBytes(indices), littleEndianData(indices))
        XCTAssertEqual(packedBytes([UInt32]()), Data())
        XCTAssertEqual(model.byteCost, data.count)
        let size = CGSize(width: 300, height: 200)
        let snapshot = try XCTUnwrap(ModelPreviewSnapshotRenderer().render(model: model, size: size, scale: 2, isDark: false))
        XCTAssertEqual(snapshot.size, size)
        XCTAssertEqual(snapshot.pixelsWide, 600)
        XCTAssertEqual(snapshot.pixelsHigh, 400)
        XCTAssertEqual(snapshot.byteCost, 600 * 400 * 4)
    }

    private final class Preview: PlatformModelPreview {
        var data: Data?
        func makeModel(_ payload: Data) -> AnyObject? {
            data = payload
            return self
        }
        func renderSnapshot(model: AnyObject, orbit: PlatformModelCameraState, size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot? {
            XCTAssertTrue(model === self)
            XCTAssertEqual(scale, 2)
            XCTAssertFalse(isDark)
            return PlatformModelSnapshot(image: self, size: size, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale))
        }
        func makeInteractiveView() -> PlatformModelPreviewView { fatalError() }
    }

    func testModelsWithoutMeshesOrWithAPartialVertexAreRefused() {
        XCTAssertThrowsError(try ModelPreviewModel(data: modelBytes([]))) { XCTAssertEqual($0 as? ModelPreviewPayloadError, .empty) }
        for positions in [[1, 2, 3, -4, 5, -6, 100, 200], [1, 2]] as [[Float]] {
            XCTAssertThrowsError(try ModelPreviewModel(data: modelBytes([(positions, [], [], [0, 0, 0])])))
        }
    }
}
