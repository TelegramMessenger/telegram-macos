import XCTest
import IOSurface
import CoreVideo
import CoreMedia
import MediaDecodeTransport
import MediaDecodeFFmpeg
import BoundedMemory
@testable import MediaDecodeXPC

final class MediaDecodeBoardTests: XCTestCase {
    private func ring(capacity: Int) throws -> IOSurface {
        guard let ring = MediaDecodeLimits.makeBytes(MDRingSize(capacity)) else { throw XCTSkip("IOSurface allocation is unavailable") }
        return ring
    }

    func testBoardMarkersMetadataSlotsAndBounds() throws {
        let board = try requireBoard()
        XCTAssertEqual(board.allocationSize, 16384)
        let first = try XCTUnwrap(MediaDecodeLimits.marker(board, slot: 0))
        let second = try XCTUnwrap(MediaDecodeLimits.marker(board, slot: 1))
        XCTAssertEqual(second.offset - first.offset, 256)
        first.state = 2; second.state = 1
        XCTAssertEqual(first.state, 2); XCTAssertEqual(second.state, 1)
        XCTAssertNil(MediaDecodeLimits.marker(board, slot: -1))
        XCTAssertNil(MediaDecodeLimits.marker(board, slot: 64))

        let last = try XCTUnwrap(MediaDecodeLimits.marker(board, slot: 63))
        last.state = 2
        let values: [Int64] = [Int64.min, Int64.max, 30000, 1024, 2048, 17, 1, 1, 1, 0]
        XCTAssertTrue(MediaDecodeLimits.writeMetadata(values, board: board, slot: 63))
        let wire = try XCTUnwrap(MediaDecodeLimits.readMetadata(board: board, slot: 63, count: 10))
        XCTAssertEqual(wire.count, 80)
        XCTAssertEqual(MediaDecodeWire.decode(wire, count: 10), values)
        XCTAssertEqual(last.state, 2)

        XCTAssertTrue(MediaDecodeLimits.writeMetadata([11], board: board, slot: 0))
        XCTAssertTrue(MediaDecodeLimits.writeMetadata([22], board: board, slot: 1))
        let snapshot = try XCTUnwrap(MediaDecodeLimits.readMetadata(board: board, slot: 0, count: 1))
        XCTAssertTrue(MediaDecodeLimits.writeMetadata([33], board: board, slot: 0))
        XCTAssertEqual(MediaDecodeWire.decode(snapshot, count: 1), [11])
        XCTAssertEqual(MediaDecodeWire.decode(try XCTUnwrap(MediaDecodeLimits.readMetadata(board: board, slot: 1, count: 1)), count: 1), [22])

        XCTAssertTrue(MediaDecodeLimits.writeMetadata(Array(repeating: 9, count: 16), board: board, slot: 0))
        XCTAssertTrue(MediaDecodeLimits.writeMetadata([7], board: board, slot: 0))
        XCTAssertEqual(MediaDecodeWire.decode(try XCTUnwrap(MediaDecodeLimits.readMetadata(board: board, slot: 0, count: 16)), count: 16), [7] + Array(repeating: 0, count: 15))

        XCTAssertFalse(MediaDecodeLimits.writeMetadata(Array(repeating: 1, count: 17), board: board, slot: 0))
        XCTAssertFalse(MediaDecodeLimits.writeMetadata([1], board: board, slot: 64))
        XCTAssertFalse(MediaDecodeLimits.writeMetadata([1], board: board, slot: -1))
        for count in [-1, 0, 17, Int.max] { XCTAssertNil(MediaDecodeLimits.readMetadata(board: board, slot: 0, count: count)) }
        XCTAssertNil(MediaDecodeLimits.readMetadata(board: board, slot: 64, count: 1))
        XCTAssertNil(MediaDecodeLimits.readMetadata(board: board, slot: -1, count: 1))

        guard let oversized = MediaDecodeLimits.makeBytes(32768) else { throw XCTSkip("IOSurface allocation is unavailable") }
        XCTAssertNil(MediaDecodeLimits.marker(oversized, slot: 0))
        XCTAssertFalse(MediaDecodeLimits.writeMetadata([1], board: oversized, slot: 0))
        XCTAssertNil(MediaDecodeLimits.readMetadata(board: oversized, slot: 0, count: 1))
    }

    func testRejectInvalidWireAndAudioLengths() throws {
        let board = try requireBoard()
        XCTAssertFalse(MediaDecodeLimits.writeMetadata([], board: board, slot: 0))
        for count in [-1, 0, 17, Int.max] { XCTAssertNil(MediaDecodeWire.decode(Data(), count: count)) }
        for length in [0, 7, 9] { XCTAssertNil(MediaDecodeWire.decode(Data(count: length), count: 1)) }
        let encoded = MediaDecodeWire.encode([Int64.min, Int64.max])
        XCTAssertEqual(MediaDecodeWire.decode((Data([0]) + encoded).dropFirst(), count: 2), [Int64.min, Int64.max])
        let capacity = MediaDecodeLimits.audioCapacity
        let ring = try XCTUnwrap(MediaDecodeLimits.makeBytes(MDRingSize(capacity)))
        XCTAssertTrue(MDRingInitialize(ring, capacity))
        XCTAssertEqual(MDRingWrite(ring, capacity, Data([7, 8]) as CFData, 0, 2), 2)
        for length in [-1, 0, 3, capacity + 1, Int.max] { XCTAssertNil(MediaDecodeLimits.readAudio(ring, count: length)) }
        XCTAssertNil(MediaDecodeLimits.readAudio(board, count: 1))
        XCTAssertEqual(MediaDecodeLimits.readAudio(ring, count: 2), Data([7, 8]))
    }

    func testPlaneValidationAndUndersizedBGRARowRejection() throws {
        XCTAssertTrue(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 7680, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 64, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 7680, bytesPerElement: 4, offset: 1, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: Int.max, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: Int.max, height: 1, bytesPerRow: Int.max, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 7680, bytesPerElement: 4, offset: -1, allocationSize: 8294400))

        _ = try requireBoard()
        if let surface = IOSurface(properties: [.width: 1920, .height: 1080, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: kCVPixelFormatType_32BGRA]) {
            XCTAssertNil(MediaDecodeLimits.pixelBuffer(surface))
        }
    }

    func testRingRejectsInvalidCapacitiesShortSurfacesAndBadTransfers() throws {
        let board = try requireBoard()
        XCTAssertFalse(MDRingInitialize(board, 300))
        XCTAssertFalse(MDRingInitialize(board, 128))
        XCTAssertFalse(MDRingInitialize(board, 1024 * 1024))
        XCTAssertEqual(MDRingWrite(board, 1024 * 1024, Data([1]) as CFData, 0, 1), 0)
        XCTAssertNil(MDRingRead(board, 1024 * 1024, 1))
        XCTAssertNil(MDRingRead(board, 300, 1))

        let ring = try ring(capacity: 256)
        XCTAssertTrue(MDRingInitialize(ring, 256))
        let bytes = Data((0 ..< 200).map { UInt8($0) })
        XCTAssertEqual(MDRingWrite(ring, 256, bytes as CFData, 0, 0), 0)
        XCTAssertEqual(MDRingWrite(ring, 256, bytes as CFData, 201, 1), 0)
        XCTAssertEqual(MDRingWrite(ring, 256, bytes as CFData, 100, 101), 0)
        XCTAssertEqual(MDRingWrite(ring, 256, Data(count: 257) as CFData, 0, 257), 0)
        XCTAssertEqual(MDRingWrite(ring, 256, Data() as CFData, 0, 0), 0)
        XCTAssertNil(MDRingRead(ring, 256, 1))
        XCTAssertEqual(MDRingWrite(ring, 256, bytes as CFData, 0, 200), 200)
        XCTAssertEqual(MDRingWrite(ring, 256, bytes as CFData, 0, 57), 0)
        XCTAssertNil(MDRingRead(ring, 256, 0))
        XCTAssertNil(MDRingRead(ring, 256, 201))
        XCTAssertNil(MDRingRead(ring, 256, 257))
        XCTAssertEqual(MDRingRead(ring, 256, 200) as Data?, bytes)
        XCTAssertEqual(MDRingWrite(ring, 256, bytes as CFData, 50, 150), 150)
        XCTAssertEqual(MDRingRead(ring, 256, 150) as Data?, bytes.subdata(in: 50 ..< 200))
    }

    func testCrashAttributionPlaneOffsetsAndPixelCopy() throws {
        let board = try requireBoard()
        for offset in [1, 3, board.allocationSize - 2, board.allocationSize, Int.max / 2] { MDCrashLeave(MDCrashEnter(board, offset)) }
        MDCrashLeave(MDCrashEnter(nil, 0))
        let marker = try XCTUnwrap(MediaDecodeLimits.marker(board, slot: 63))
        XCTAssertEqual(marker.withCrashAttribution { 7 }, 7)
        marker.cancelled = true
        XCTAssertTrue(marker.cancelled); XCTAssertEqual(marker.state, 0)

        let planar64 = try makePixelBuffer(width: 64, height: 48, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let planarSurface = try XCTUnwrap(CVPixelBufferGetIOSurface(planar64)?.takeUnretainedValue())
        let luma = MDSurfacePlaneOffset(planarSurface, 0), chroma = MDSurfacePlaneOffset(planarSurface, 1)
        XCTAssertGreaterThanOrEqual(luma, 0)
        XCTAssertGreaterThan(chroma, luma)
        XCTAssertLessThan(chroma, Int64(IOSurfaceGetAllocSize(planarSurface)))
        XCTAssertEqual(MDSurfacePlaneOffset(planarSurface, 7), -1)
        XCTAssertNotNil(MediaDecodeLimits.pixelBuffer(planarSurface))

        let source = try makePixelBuffer(width: 16, height: 8)
        let destination = try makePixelBuffer(width: 16, height: 8)
        let smaller = try makePixelBuffer(width: 8, height: 8)
        let planar = try makePixelBuffer(width: 16, height: 8, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let sourceSurface = try XCTUnwrap(CVPixelBufferGetIOSurface(source)?.takeUnretainedValue())
        let destinationSurface = try XCTUnwrap(CVPixelBufferGetIOSurface(destination)?.takeUnretainedValue())
        let row = CVPixelBufferGetBytesPerRow(source)
        let pattern = Data((0 ..< row * 8).map { UInt8(truncatingIfNeeded: $0 * 7) })
        XCTAssertTrue(SurfaceBytes.write(pattern, to: sourceSurface, at: 0))
        XCTAssertTrue(MDPixelBufferCopyBGRA(source, destination))
        let destinationRow = CVPixelBufferGetBytesPerRow(destination)
        for line in 0 ..< 8 {
            XCTAssertEqual(SurfaceBytes.copy(destinationSurface, offset: line * destinationRow, count: 64), pattern.subdata(in: line * row ..< line * row + 64))
        }
        XCTAssertFalse(MDPixelBufferCopyBGRA(source, smaller))
        XCTAssertFalse(MDPixelBufferCopyBGRA(planar, destination))
    }

    func testDecodedFrameAudioFileCopyAndPixelHelperBounds() throws {
        let ring = try ring(capacity: 256)
        XCTAssertTrue(MDRingInitialize(ring, 256))
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: 8, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: 8, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block, CMBlockBufferFillDataBytes(with: 7, blockBuffer: block, offsetIntoDestination: 0, dataLength: 8) == noErr else { return XCTFail("block buffer") }
        var frame = MDDecodedFrame()
        XCTAssertFalse(MDDecodedFrameHasAudio(&frame))
        XCTAssertNil(MDDecodedFrameCopyAudio(&frame) as Data?)
        XCTAssertEqual(MDDecodedFrameWriteAudio(&frame, ring, 256), 0)
        let storage = NSMutableData(length: 16)!
        XCTAssertFalse(MDDecodedFrameSetAudio(&frame, block, storage as CFMutableData, 0))
        XCTAssertFalse(MDDecodedFrameSetAudio(&frame, block, storage as CFMutableData, 9))
        XCTAssertFalse(MDDecodedFrameSetAudio(&frame, block, NSMutableData(length: 4)! as CFMutableData, 8))
        XCTAssertFalse(MDDecodedFrameHasAudio(&frame))
        XCTAssertTrue(MDDecodedFrameSetAudio(&frame, block, storage as CFMutableData, 8))
        XCTAssertTrue(MDDecodedFrameHasAudio(&frame))
        XCTAssertEqual(frame.audioByteCount, 8)
        XCTAssertEqual(MDDecodedFrameCopyAudio(&frame) as Data?, Data(repeating: 7, count: 8))
        XCTAssertEqual(MDDecodedFrameWriteAudio(&frame, ring, 4), 0)
        XCTAssertEqual(MDDecodedFrameWriteAudio(&frame, ring, 256), 8)
        XCTAssertEqual(MDRingRead(ring, 256, 8) as Data?, Data(repeating: 7, count: 8))
        withExtendedLifetime(storage) {}

        try withTempFile(data: Data([1, 2, 3, 4])) { url in
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            XCTAssertEqual(MDFileCopyBytes(file.fileDescriptor, 4) as Data?, Data([1, 2, 3, 4]))
            XCTAssertEqual(MDFileCopyBytes(file.fileDescriptor, 2) as Data?, Data([1, 2]))
            XCTAssertNil(MDFileCopyBytes(file.fileDescriptor, 5))
            XCTAssertNil(MDFileCopyBytes(file.fileDescriptor, 0))
            XCTAssertNil(MDFileCopyBytes(-1, 4))
        }

        let packed = try makePixelBuffer(width: 16, height: 8)
        let planar = try makePixelBuffer(width: 16, height: 8, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let output = try makePixelBuffer(width: 16, height: 8, format: kCVPixelFormatType_4444AYpCbCr8, surfaceBacked: false)
        let row = CVPixelBufferGetBytesPerRow(packed)
        XCTAssertNotNil(MDPixelBufferCreateDataProvider(packed, row * 8))
        XCTAssertNil(MDPixelBufferCreateDataProvider(packed, 0))
        XCTAssertNil(MDPixelBufferCreateDataProvider(packed, CVPixelBufferGetDataSize(packed) + 1))
        XCTAssertNil(MDPixelBufferCreateDataProvider(planar, 16))
        XCTAssertNotNil(MDPixelBufferCreateWebM(packed, 16, 8, 64, false, false))
        XCTAssertNil(MDPixelBufferCreateWebM(packed, 0, 8, 64, false, false))
        XCTAssertNil(MDPixelBufferCreateWebM(packed, 16, 8, 63, false, false))
        XCTAssertNil(MDPixelBufferCreateWebM(packed, Int.max / 2, 8, Int.max, false, false))
        XCTAssertNil(MDPixelBufferCreateWebM(output, 16, 8, 64, false, false))
        XCTAssertTrue(MDPixelBufferResampleYUV(planar, output, 0, false, MediaDecodeLimits.maximumSurfaceBytes))
        XCTAssertFalse(MDPixelBufferResampleYUV(packed, output, 0, false, MediaDecodeLimits.maximumSurfaceBytes))
        XCTAssertFalse(MDPixelBufferResampleYUV(planar, planar, 0, false, MediaDecodeLimits.maximumSurfaceBytes))
        XCTAssertFalse(MDPixelBufferResampleYUV(planar, output, 0, false, 64))
    }
}
