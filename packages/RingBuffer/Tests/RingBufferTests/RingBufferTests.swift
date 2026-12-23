import Foundation
import XCTest
import RingBuffer

final class RingBufferTests: XCTestCase {
    func testInitializationRoundsLengthToWholePages() {
        var buffer = TPCircularBuffer()
        XCTAssertTrue(TPCircularBufferInit(&buffer, 17))
        XCTAssertGreaterThanOrEqual(buffer.length, 17)
        XCTAssertEqual(buffer.length % 4096, 0)
        XCTAssertEqual(buffer.fillCount, 0)
        TPCircularBufferCleanup(&buffer)
    }

    func testMirroredMemoryKeepsWrappedDataContiguous() throws {
        var buffer = TPCircularBuffer()
        XCTAssertTrue(TPCircularBufferInit(&buffer, 128))
        defer { TPCircularBufferCleanup(&buffer) }

        let capacity = Int(buffer.length)
        let first = [UInt8](repeating: 7, count: capacity - 8)
        XCTAssertTrue(TPCircularBufferProduceBytes(&buffer, first, Int32(first.count)))
        TPCircularBufferConsume(&buffer, Int32(capacity - 16))

        let crossing = (0 ..< 32).map { UInt8($0) }
        XCTAssertTrue(TPCircularBufferProduceBytes(&buffer, crossing, Int32(crossing.count)))

        var available: Int32 = 0
        let tail = try XCTUnwrap(TPCircularBufferTail(&buffer, &available))
        XCTAssertEqual(available, 40)
        XCTAssertEqual(Data(bytes: tail, count: Int(available)), Data(first.suffix(8)) + Data(crossing))

        TPCircularBufferConsume(&buffer, 16)
        let wrapped = try XCTUnwrap(TPCircularBufferTail(&buffer, &available))
        XCTAssertEqual(wrapped, buffer.buffer)
        XCTAssertEqual(available, 24)
        XCTAssertEqual(Data(bytes: wrapped, count: Int(available)), Data(crossing.dropFirst(8)))

        TPCircularBufferConsume(&buffer, available)
        XCTAssertNil(TPCircularBufferTail(&buffer, &available))
        XCTAssertEqual(available, 0)
        XCTAssertEqual(buffer.fillCount, 0)
    }

    func testProduceBytesRejectsInsufficientSpace() {
        var buffer = TPCircularBuffer()
        XCTAssertTrue(TPCircularBufferInit(&buffer, 64))
        defer { TPCircularBufferCleanup(&buffer) }

        let capacity = Int(buffer.length)
        let bytes = [UInt8](repeating: 3, count: capacity)
        XCTAssertTrue(TPCircularBufferProduceBytes(&buffer, bytes, Int32(bytes.count)))
        XCTAssertFalse(TPCircularBufferProduceBytes(&buffer, bytes, 1))
    }

    func testClearReturnsBufferToEmptyState() {
        var buffer = TPCircularBuffer()
        XCTAssertTrue(TPCircularBufferInit(&buffer, 64))
        defer { TPCircularBufferCleanup(&buffer) }

        let bytes: [UInt8] = [1, 2, 3]
        XCTAssertTrue(TPCircularBufferProduceBytes(&buffer, bytes, Int32(bytes.count)))
        TPCircularBufferClear(&buffer)
        var available: Int32 = 0
        XCTAssertNil(TPCircularBufferTail(&buffer, &available))
        XCTAssertEqual(available, 0)
        XCTAssertEqual(buffer.fillCount, 0)
    }

    func testRepeatedInitializationAndCleanup() {
        for _ in 0 ..< 100 {
            var buffer = TPCircularBuffer()
            XCTAssertTrue(TPCircularBufferInit(&buffer, 256))
            TPCircularBufferCleanup(&buffer)
            XCTAssertNil(buffer.buffer)
        }
    }
}
