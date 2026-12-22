import XCTest
import Postbox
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
            return .single(MediaResourceData(path: folder.appendingPathComponent("\(id)").path, offset: 0, size: size, complete: size > 0))
        }).start(next: { result = $0 })
        return result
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
