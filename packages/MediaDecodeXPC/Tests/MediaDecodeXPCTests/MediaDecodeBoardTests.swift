import XCTest
import IOSurface
import CoreVideo
import MediaDecodeTransport
@testable import MediaDecodeXPC

final class MediaDecodeBoardTests: XCTestCase {
    private func board() throws -> IOSurface {
        guard let board = MediaDecodeLimits.makeBoard() else {
            throw XCTSkip("IOSurface allocation is unavailable")
        }
        return board
    }

    func testBoardHasFixedAllocationAndIndependentMarkers() throws {
        let board = try board()
        XCTAssertEqual(board.allocationSize, 16384)
        let first = try XCTUnwrap(MediaDecodeLimits.marker(board, slot: 0))
        let second = try XCTUnwrap(MediaDecodeLimits.marker(board, slot: 1))
        XCTAssertEqual(second - first, 256)
        MDAtomicStore32(first, 2)
        MDAtomicStore32(second, 1)
        XCTAssertEqual(MDAtomicLoad32(first), 2)
        XCTAssertEqual(MDAtomicLoad32(second), 1)
        XCTAssertNil(MediaDecodeLimits.marker(board, slot: -1))
        XCTAssertNil(MediaDecodeLimits.marker(board, slot: 64))
    }

    func testMetadataUsesFixedSlotWithoutOverwritingAttribution() throws {
        let board = try board()
        let marker = try XCTUnwrap(MediaDecodeLimits.marker(board, slot: 63))
        MDAtomicStore32(marker, 2)
        let values: [Int64] = [Int64.min, Int64.max, 30000, 1024, 2048, 17, 1, 1, 1, 0]
        XCTAssertTrue(MediaDecodeLimits.writeMetadata(values, board: board, slot: 63))
        let wire = try XCTUnwrap(MediaDecodeLimits.readMetadata(board: board, slot: 63, count: 10))
        XCTAssertEqual(wire.count, 80)
        XCTAssertEqual(MediaDecodeWire.decode(wire, count: 10), values)
        XCTAssertEqual(MDAtomicLoad32(marker), 2)
    }

    func testMetadataSnapshotIsOwnedAndAdjacentSlotsStaySeparate() throws {
        let board = try board()
        XCTAssertTrue(MediaDecodeLimits.writeMetadata([11], board: board, slot: 0))
        XCTAssertTrue(MediaDecodeLimits.writeMetadata([22], board: board, slot: 1))
        let snapshot = try XCTUnwrap(MediaDecodeLimits.readMetadata(board: board, slot: 0, count: 1))
        XCTAssertTrue(MediaDecodeLimits.writeMetadata([33], board: board, slot: 0))
        XCTAssertEqual(MediaDecodeWire.decode(snapshot, count: 1), [11])
        let second = try XCTUnwrap(MediaDecodeLimits.readMetadata(board: board, slot: 1, count: 1))
        XCTAssertEqual(MediaDecodeWire.decode(second, count: 1), [22])
    }

    func testMetadataRejectsUnboundedCountsAndSlots() throws {
        let board = try board()
        XCTAssertFalse(MediaDecodeLimits.writeMetadata(Array(repeating: 1, count: 17), board: board, slot: 0))
        XCTAssertFalse(MediaDecodeLimits.writeMetadata([1], board: board, slot: 64))
        XCTAssertFalse(MediaDecodeLimits.writeMetadata([1], board: board, slot: -1))
        for count in [-1, 17, Int.max] {
            XCTAssertNil(MediaDecodeLimits.readMetadata(board: board, slot: 0, count: count))
        }
        XCTAssertNil(MediaDecodeLimits.readMetadata(board: board, slot: 64, count: 1))
        XCTAssertNil(MediaDecodeLimits.readMetadata(board: board, slot: -1, count: 1))
    }

    func testShortMetadataClearsTheRemainder() throws {
        let board = try board()
        XCTAssertTrue(MediaDecodeLimits.writeMetadata(Array(repeating: 9, count: 16), board: board, slot: 0))
        XCTAssertTrue(MediaDecodeLimits.writeMetadata([7], board: board, slot: 0))
        let wire = try XCTUnwrap(MediaDecodeLimits.readMetadata(board: board, slot: 0, count: 16))
        XCTAssertEqual(MediaDecodeWire.decode(wire, count: 16), [7] + Array(repeating: 0, count: 15))
    }

    func testOversizedBoardCannotSupplyMarkersOrMetadata() throws {
        guard let board = MediaDecodeLimits.makeBytes(32768) else {
            throw XCTSkip("IOSurface allocation is unavailable")
        }
        XCTAssertNil(MediaDecodeLimits.marker(board, slot: 0))
        XCTAssertFalse(MediaDecodeLimits.writeMetadata([1], board: board, slot: 0))
        XCTAssertNil(MediaDecodeLimits.readMetadata(board: board, slot: 0, count: 1))
    }

    func testPlaneValidationRejectsShortRowsAndOverflow() {
        XCTAssertTrue(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 7680, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 64, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 7680, bytesPerElement: 4, offset: 1, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: Int.max, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: Int.max, height: 1, bytesPerRow: Int.max, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 7680, bytesPerElement: 4, offset: -1, allocationSize: 8294400))
    }

    func testPixelBufferRejectsAnUndersizedBGRARow() throws {
        guard let availability = MediaDecodeLimits.makeBytes(16384) else {
            throw XCTSkip("IOSurface allocation is unavailable")
        }
        _ = availability
        guard let surface = IOSurface(properties: [.width: 1920, .height: 1080, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: kCVPixelFormatType_32BGRA]) else {
            return
        }
        XCTAssertNil(MediaDecodeLimits.pixelBuffer(surface))
    }
}
