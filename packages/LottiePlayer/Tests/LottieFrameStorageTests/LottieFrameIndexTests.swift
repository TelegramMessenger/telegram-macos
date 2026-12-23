import Foundation
import XCTest
@testable import LottieFrameStorage

final class LottieFrameIndexTests: XCTestCase {
    private func legacyIndex(offset: Int = 6, length: Int = 8, fps: Int = 30) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "fps": fps, "startFrame": 2, "endFrame": 4,
            "dest": ["2": ["offset": 0, "length": 6, "finished": true],
                     "3": ["offset": offset, "length": length, "finished": false]]
        ], format: .binary, options: 0)
    }

    func testReadsExistingIndexAndPersistsCompletion() throws {
        var index = try XCTUnwrap(LottieFrameIndex.decode(legacyIndex(), frameSize: 8))
        XCTAssertEqual([index.fps, index.startFrame, index.endFrame], [30, 2, 4])
        XCTAssertEqual(index.dest[3]?.offset, 6)
        XCTAssertEqual(index.dest[3]?.length, 8)
        XCTAssertFalse(index.isComplete)
        index.isComplete = true
        let saved = try PropertyListEncoder().encode(index)
        let restored = try XCTUnwrap(LottieFrameIndex.decode(saved, frameSize: 8))
        XCTAssertTrue(restored.isComplete)
        XCTAssertEqual(restored.dest[2]?.length, 6)
        XCTAssertFalse(LottieFrameIndex().isComplete)
    }

    func testDiscardsInvalidIndexes() throws {
        XCTAssertNil(LottieFrameIndex.decode(Data(), frameSize: 8))
        XCTAssertNil(try LottieFrameIndex.decode(legacyIndex(fps: Int(Int32.max) + 1), frameSize: 8))
        XCTAssertNil(try LottieFrameIndex.decode(legacyIndex(offset: -1), frameSize: 8))
        XCTAssertNil(try LottieFrameIndex.decode(legacyIndex(offset: .max), frameSize: 8))
        XCTAssertNil(try LottieFrameIndex.decode(legacyIndex(length: 0), frameSize: 8))
        XCTAssertNil(try LottieFrameIndex.decode(legacyIndex(length: 9), frameSize: 8))
    }
}
