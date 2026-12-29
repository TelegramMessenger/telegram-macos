import XCTest
import SwiftSignalKit
import TelegramCore
import TelegramUtils
@testable import TelegramMediaImages

final class CachedImageBytesTests: XCTestCase {
    private let tiny = Data([1, 40, 40, 7, 7])

    private func bytes(widths: [Int32], cached: [Int64: Data], inline: Data?) throws -> Data? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (id, data) in cached {
            try data.write(to: folder.appendingPathComponent("\(id)"))
        }
        let representations = widths.map {
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: $0, height: $0), resource: LocalFileMediaResource(fileId: Int64($0)), progressiveSizes: [], immediateThumbnailData: nil)
        }
        var result: Data?
        _ = cachedImageBytes(representations, inlineThumbnail: inline, limit: 16, resourceData: { resource in
            let id = (resource as? LocalFileMediaResource)?.fileId ?? 0
            let size = Int64(cached[id]?.count ?? 0)
            return .single(EngineRawMediaResourceData(path: folder.appendingPathComponent("\(id)").path, offset: 0, size: size, complete: size > 0))
        }).start(next: { result = $0 })
        return result
    }

    func testPrerenderedStickerCompletionAndCacheIdentity() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), bytes = Data([1, 2])
        defer { try? FileManager.default.removeItem(at: path) }
        try bytes.write(to: path)
        let cloud = CloudDocumentMediaResource(datacenterId: 2, fileId: 42, accessHash: 1, size: 2, fileReference: nil, fileName: nil)
        for (resource, representation, identity) in [
            (cloud, CachedDiceRepresentation(emoji: "🎲", value: "3", size: CGSize(width: 40, height: 60)), "cloud:\(cloud.id.stringRepresentation)|🎲3:dice2:2"),
            (LocalFileReferenceMediaResource(localFilePath: "", randomId: 0), CachedSlotMachineRepresentation(value: .init(rawValue: 1), size: CGSize(width: 40, height: 60)), nil),
        ] as [(EngineRawMediaResource, EngineRawCachedMediaResourceRepresentation, String?)] {
            let complete = prerenderedStickerTransformation(EngineRawMediaResourceData(path: path.path, offset: 0, size: 2, complete: true), resource: resource, representation: representation, scale: 1).data
            let partial = prerenderedStickerTransformation(EngineRawMediaResourceData(path: path.path, offset: 0, size: 2, complete: false), resource: resource, representation: representation, scale: 1).data
            XCTAssertEqual([complete.fullSizeData, partial.fullSizeData], [bytes, nil])
            XCTAssertEqual([complete.fullSizeIdentity, partial.fullSizeIdentity], [identity, nil])
            XCTAssertEqual([complete.fullSizeComplete, partial.fullSizeComplete], [true, false])
        }
    }

    func testUsesALargerSizeWhenTheFirstIsNotCached() throws {
        XCTAssertEqual(try bytes(widths: [90, 320, 800], cached: [800: Data([8])], inline: tiny), Data([8]))
    }

    func testPrefersTheSmallestCachedSize() throws {
        XCTAssertEqual(try bytes(widths: [800, 320, 90], cached: [800: Data([8]), 320: Data([3])], inline: tiny), Data([3]))
    }

    func testSkipsCachedSizesOverTheLimit() throws {
        XCTAssertEqual(try bytes(widths: [90, 320], cached: [90: Data(count: 17), 320: Data([3])], inline: tiny), Data([3]))
    }

    func testFallsBackToTheInlineThumbnail() throws {
        let expected = try XCTUnwrap(decodeTinyThumbnail(data: tiny))
        XCTAssertEqual(try bytes(widths: [90, 320], cached: [:], inline: tiny), expected)
        XCTAssertEqual(try bytes(widths: [], cached: [:], inline: tiny), expected)
    }

    func testReturnsNothingWithoutACachedSizeOrThumbnail() throws {
        XCTAssertNil(try bytes(widths: [90], cached: [:], inline: nil))
    }
}
