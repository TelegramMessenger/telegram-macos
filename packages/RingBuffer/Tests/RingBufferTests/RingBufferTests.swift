#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif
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

    func testMirroredMemoryKeepsWrappedDataContiguous() {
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
        guard let tail = TPCircularBufferTail(&buffer, &available) else {
            return XCTFail("produced bytes must be readable")
        }
        XCTAssertEqual(available, 40)
        var output = [UInt8](repeating: 0, count: Int(available))
        memcpy(&output, tail, output.count)
        XCTAssertEqual(Array(output.prefix(8)), [UInt8](repeating: 7, count: 8))
        XCTAssertEqual(Array(output.dropFirst(8)), crossing)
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
