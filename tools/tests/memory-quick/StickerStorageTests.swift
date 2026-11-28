import Foundation
import XCTest
@testable import FlatBuffers
import FlatSerialization

final class StickerStorageTests: XCTestCase {
    func serializedFile() -> Data {
        var builder = FlatBufferBuilder(initialSize: 1024)
        let offset = TelegramMediaFile().encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        return builder.data
    }

    func testStickerDecoderSharesSerializedBytesWithFlatBuffer() {
        let original = serializedFile()
        let item = StickerPackItem(decoder: PostboxDecoder(data: original))
        item.file._wrappedData!.withUnsafeBytes { bytes in
            XCTAssertEqual(bytes.baseAddress, UnsafeRawPointer(item.file._wrapped!.__buffer.memory))
        }
        XCTAssertEqual(item.file._wrappedData, original)
        XCTAssertEqual(Int(bitPattern: item.file._wrapped!.__buffer.memory) % MemoryLayout<UInt64>.alignment, 0)
    }

    func testSerializedStickerInitializerSharesSerializedBytesWithFlatBuffer() {
        let item = StickerPackItem(index: ItemCollectionItemIndex(index: 1, id: 2), serializedFile: serializedFile(), indexKeys: [])!
        item.file._wrappedData!.withUnsafeBytes { bytes in
            XCTAssertEqual(bytes.baseAddress, UnsafeRawPointer(item.file._wrapped!.__buffer.memory))
        }
    }

    func testAccessorReleasesInputAfterLastReader() {
        var released = false
        var item: StickerPackItem?
        autoreleasepool {
            let payload = serializedFile()
            let pointer = UnsafeMutableRawPointer.allocate(byteCount: payload.count, alignment: 16)
            payload.copyBytes(to: pointer.assumingMemoryBound(to: UInt8.self), count: payload.count)
            let data = Data(bytesNoCopy: pointer, count: payload.count, deallocator: .custom { pointer, _ in
                pointer.deallocate()
                released = true
            })
            item = StickerPackItem(index: ItemCollectionItemIndex(index: 1, id: 2), serializedFile: data, indexKeys: [])
        }
        XCTAssertFalse(released)
        XCTAssertEqual(item!.file._parse().id, 42)
        item = nil
        XCTAssertTrue(released)
    }

    func testEscapedFlatBufferAndDataKeepBytesAliveIndependently() {
        var escaped: TelegramCore_TelegramMediaFile?
        var data: Data?
        var released = false
        autoreleasepool {
            let payload = serializedFile()
            let pointer = UnsafeMutableRawPointer.allocate(byteCount: payload.count, alignment: 16)
            payload.copyBytes(to: pointer.assumingMemoryBound(to: UInt8.self), count: payload.count)
            let input = Data(bytesNoCopy: pointer, count: payload.count, deallocator: .custom { pointer, _ in
                pointer.deallocate()
                released = true
            })
            let item = StickerPackItem(decoder: PostboxDecoder(data: input))
            escaped = item.file._wrapped
            data = item.file._wrappedData
        }
        XCTAssertFalse(released)
        XCTAssertEqual(escaped!.mimeType, "application/x-tgsticker")
        escaped = nil
        XCTAssertFalse(released)
        var buffer = ByteBuffer(data: data!)
        let reparsed: TelegramCore_TelegramMediaFile = FlatBuffers_getRoot(byteBuffer: &buffer)
        XCTAssertEqual(reparsed.fileId.id, 42)
        data = nil
        XCTAssertTrue(released)
    }

    func testAccessorKeepsUnownedBufferInputAlive() {
        var released = false
        var accessor: TelegramMediaFile.Accessor?
        autoreleasepool {
            let payload = serializedFile()
            let pointer = UnsafeMutableRawPointer.allocate(byteCount: payload.count, alignment: 16)
            payload.copyBytes(to: pointer.assumingMemoryBound(to: UInt8.self), count: payload.count)
            let data = Data(bytesNoCopy: pointer, count: payload.count, deallocator: .custom { pointer, _ in
                pointer.deallocate()
                released = true
            })
            var buffer = ByteBuffer(assumingMemoryBound: pointer, capacity: payload.count)
            let root: TelegramCore_TelegramMediaFile = FlatBuffers_getRoot(byteBuffer: &buffer)
            accessor = TelegramMediaFile.Accessor(root, data)
        }
        XCTAssertFalse(released)
        XCTAssertEqual(accessor!._wrapped!.mimeType, "application/x-tgsticker")
        accessor = nil
        XCTAssertTrue(released)
    }

    func testAccessorCopyEncodingAndEqualityPreserveBytes() {
        let payload = serializedFile()
        var item: StickerPackItem? = StickerPackItem(decoder: PostboxDecoder(data: payload))
        let copy = item!.file
        let equal = StickerPackItem(decoder: PostboxDecoder(data: payload))
        XCTAssertEqual(copy, equal.file)
        let encoder = PostboxEncoder()
        item!.encode(encoder)
        XCTAssertEqual(encoder.data, payload)
        item = nil
        XCTAssertEqual(copy._parse(), TelegramMediaFile())
        XCTAssertEqual(copy, TelegramMediaFile.Accessor(TelegramMediaFile()))
    }

    func testAccessorPreservesSerializedBytesAfterFlatBufferMutation() {
        let payload = serializedFile()
        let item = StickerPackItem(decoder: PostboxDecoder(data: payload))
        let buffer = item.file._wrapped!.__buffer!
        let position = buffer.read(def: UOffset.self, position: buffer.reader)
        let table = Table(bb: buffer, position: Int32(position))
        XCTAssertTrue(table.mutate(Int64(8192), index: table.offset(20)))
        XCTAssertEqual(item.file._wrapped!.size, 8192)
        XCTAssertEqual(item.file._wrappedData, payload)
        let encoder = PostboxEncoder()
        item.encode(encoder)
        XCTAssertEqual(encoder.data, payload)
    }

    func testAccessorPreservesPrefixedSerializedData() {
        var builder = FlatBufferBuilder(initialSize: 1024)
        let offset = TelegramMediaFile().encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset, addPrefix: true)
        let payload = builder.data
        var buffer = ByteBuffer(data: payload)
        let root: TelegramCore_TelegramMediaFile = getPrefixedSizeRoot(byteBuffer: &buffer)
        let accessor = TelegramMediaFile.Accessor(root, payload)
        XCTAssertEqual(accessor._wrappedData, payload)
        XCTAssertEqual(accessor._wrapped!.fileId.id, 42)
    }

    func testConcurrentAccessorConstructionSharesOnePayload() {
        let payload = serializedFile()
        var buffer = ByteBuffer(data: payload)
        let root: TelegramCore_TelegramMediaFile = FlatBuffers_getRoot(byteBuffer: &buffer)
        let failures = NSLock()
        var mismatch = false
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            let accessor = TelegramMediaFile.Accessor(root, payload)
            let matches = accessor._wrappedData!.withUnsafeBytes { $0.baseAddress == UnsafeRawPointer(root.__buffer.memory) }
            if !matches || accessor._wrappedData != payload {
                failures.lock()
                mismatch = true
                failures.unlock()
            }
        }
        XCTAssertFalse(mismatch)
    }

    func testConcurrentAccessorReadsKeepIdenticalBytes() {
        let item = StickerPackItem(decoder: PostboxDecoder(data: serializedFile()))
        let payload = item.file._wrappedData!
        let failures = NSLock()
        var mismatch = false
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            let accessor = item.file
            if accessor._wrappedData != payload || accessor._wrapped!.fileId.id != 42 || accessor._wrapped!.mimeType != "application/x-tgsticker" {
                failures.lock()
                mismatch = true
                failures.unlock()
            }
        }
        XCTAssertFalse(mismatch)
    }

}

let suite = StickerStorageTests.defaultTestSuite
suite.run()
exit(suite.testRun!.hasSucceeded ? 0 : 1)
