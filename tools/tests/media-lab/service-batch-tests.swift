func MDAtomicLoad32(_ pointer: UnsafeMutableRawPointer) -> UInt32 { 0 }
import Foundation
import CoreMedia
import XCTest

protocol MediaDecodeInputXPC {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void)
}

final class MediaDecodeWatchdog {
    static let shared = MediaDecodeWatchdog()
    func suspend(marker: UnsafeMutableRawPointer) {}
    func resume(marker: UnsafeMutableRawPointer) {}
}

BATCH_READER_IMPLEMENTATION

private final class Input: MediaDecodeInputXPC {
    var handler: () -> Data? = { Data([1]) }
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { reply(handler()) }
}

private final class IOSurface {
    let allocationSize = MediaDecodeLimits.audioCapacity
    let baseAddress = UnsafeMutableRawPointer.allocate(byteCount: MediaDecodeLimits.audioCapacity, alignment: 64)
    var metadata: [Int64] = []
    deinit { baseAddress.deallocate() }
}

private enum MediaDecodeLimits {
    static let audioCapacity = 256
    static func writeMetadata(_ values: [Int64], board: IOSurface, slot: Int32) -> Bool { board.metadata = values; return true }
}

private struct MediaDecodeAudioRecord {
    let data: Data
    let pts: CMTime
    let sampleCount: Int
}

private enum MediaDecodeAudioBatch {
    static let maximumCount = 32
    static let headerSize = 32
    static func encode(_ records: [MediaDecodeAudioRecord], channels: Int) -> Data? { Data(records.map { UInt8($0.pts.value) }) }
}

private var ringWriteEnabled = true

private func MDRingWrite(_ destination: UnsafeMutableRawPointer, _ allocation: Int, _ capacity: Int, _ bytes: UnsafeRawPointer?, _ count: Int) -> Int {
    guard ringWriteEnabled else { return 0 }
    destination.copyMemory(from: bytes!, byteCount: count)
    return count
}

private struct MDDecodedFrame {
    var pixelBuffer: UnsafeRawPointer?
    var audioBytes: UnsafePointer<UInt8>?
    var pts: Int64 = 0
    var timescale: Int32 = 48000
    var sampleCount: Int32 = 1
    var audioByteCount: Int32 = 4
    var sampleRate: Int32 = 44100
    var channels: Int32 = 2
}

private struct Info { let sampleRate: Int32 = 44100; let channels: Int32 = 2 }
private func MDDecoderGetInfo(_ decoder: OpaquePointer) -> Info { Info() }
private func MDDecodedFrameRelease(_ frame: inout MDDecodedFrame) {}

private final class Decoder {
    let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: 4)
    var position: Int64 = 0
    var count: Int64 = 8
    var status: Int32 = 0
    var before: (Int64) -> Void = { _ in }
    var largePacket: Int64?
    var pointer: OpaquePointer { OpaquePointer(Unmanaged.passUnretained(self).toOpaque()) }
    init() { bytes.initialize(repeating: 1, count: 4) }
    deinit { bytes.deallocate() }
}

private func MDDecoderRead(_ decoder: OpaquePointer, _ frame: inout MDDecodedFrame) -> Int32 {
    let decoder = Unmanaged<Decoder>.fromOpaque(UnsafeRawPointer(decoder)).takeUnretainedValue()
    decoder.before(decoder.position)
    guard decoder.position < decoder.count else { return decoder.status }
    frame.audioBytes = UnsafePointer(decoder.bytes)
    frame.pts = decoder.position
    if decoder.largePacket == decoder.position { frame.audioByteCount = 0 }
    decoder.position += 1
    return 1
}

private final class Service {
    final class Entry {
        let ring: IOSurface? = IOSurface()
        let board = IOSurface()
        let slot: Int32 = 0
        var audioStarted = true
        var batchAudio = false
        var preparedAudio: (data: Data, count: Int, ended: Bool)?
        var pendingAudio: MediaDecodeAudioRecord?
        var audioEnd: Int32?
        var input: MediaDecodeInputReader?
    }
BATCH_METHOD_IMPLEMENTATION
}

final class ServiceBatchRuntimeTests: XCTestCase {
    func testPrefetchDoesNotOverwriteAnUnconsumedReply() {
        let service = Service()
        let entry = Service.Entry()
        let decoder = Decoder()
        entry.audioStarted = false
        service.readAudioBatch(entry, decoder: decoder.pointer) { status, _ in XCTAssertEqual(status, 2) }
        let first = entry.board.metadata
        let firstByte = entry.ring!.baseAddress.load(as: UInt8.self)
        service.readAudioBatch(entry, decoder: decoder.pointer, prefetch: true) { status, _ in XCTAssertEqual(status, 2) }
        XCTAssertEqual(entry.board.metadata, first)
        XCTAssertEqual(entry.ring!.baseAddress.load(as: UInt8.self), firstByte)
        XCTAssertNotNil(entry.preparedAudio)
        let decoded = decoder.position
        service.readAudioBatch(entry, decoder: decoder.pointer) { status, _ in XCTAssertEqual(status, 2) }
        XCTAssertEqual(decoder.position, decoded)
        XCTAssertEqual(entry.board.metadata[0], decoded - 1)
        XCTAssertEqual(entry.ring!.baseAddress.load(as: UInt8.self), 1)
        XCTAssertNil(entry.preparedAudio)
    }

    func testSmallCompleteRangeInputCanBeReadAheadWithoutAnotherRequest() {
        let input = Input()
        let marker = UnsafeMutableRawPointer.allocate(byteCount: 4, alignment: 4)
        defer { marker.deallocate() }
        let reader = MediaDecodeInputReader(input: input, marker: marker, size: 20)
        var requests = 0
        input.handler = { requests += 1; return Data(0..<20) }
        let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        defer { bytes.deallocate() }
        XCTAssertFalse(reader.isBuffered)
        XCTAssertEqual(reader.read(offset: 0, destination: bytes, count: 64), 20)
        XCTAssertTrue(reader.isBuffered)
        XCTAssertEqual(reader.read(offset: 12, destination: bytes, count: 64), 8)
        XCTAssertEqual(bytes[0], 12)
        XCTAssertEqual(requests, 1)
        reader.cancel()
        XCTAssertEqual(reader.read(offset: 0, destination: bytes, count: 64), -1)
    }

    func testPrefetchedEOFAndFailureFollowAllPreparedPackets() {
        for terminal: Int32 in [0, -1] {
            let service = Service()
            let entry = Service.Entry()
            let decoder = Decoder()
            decoder.count = 3
            decoder.status = terminal
            service.readAudioBatch(entry, decoder: decoder.pointer, prefetch: true) { status, _ in XCTAssertEqual(status, 2) }
            XCTAssertTrue(entry.board.metadata.isEmpty)
            service.readAudioBatch(entry, decoder: decoder.pointer) { status, _ in XCTAssertEqual(status, 2) }
            XCTAssertEqual(entry.board.metadata[0], 3)
            XCTAssertEqual(entry.board.metadata[2], terminal == 0 ? 1 : 0)
            service.readAudioBatch(entry, decoder: decoder.pointer) { status, _ in XCTAssertEqual(status, terminal) }
        }
    }

    func testPartialAndLargeRangeInputsRemainDemandDriven() {
        for (size, returned) in [(20, 10), (65537, 65537)] {
            let input = Input()
            input.handler = { Data(repeating: 3, count: returned) }
            let marker = UnsafeMutableRawPointer.allocate(byteCount: 4, alignment: 4)
            let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: 131072)
            defer { marker.deallocate(); bytes.deallocate() }
            let reader = MediaDecodeInputReader(input: input, marker: marker, size: Int64(size))
            XCTAssertEqual(reader.read(offset: 0, destination: bytes, count: 131072), Int32(returned))
            XCTAssertFalse(reader.isBuffered)
        }
    }

    func testRangeInputBatchesAlreadyAvailablePackets() {
        let service = Service()
        let entry = Service.Entry()
        let decoder = Decoder()
        var packets: [Int64] = []
        var replies = 0
        while entry.audioEnd == nil || entry.pendingAudio != nil {
            service.readAudioBatch(entry, decoder: decoder.pointer) { status, _ in
                if status == 2 {
                    replies += 1
                    packets += self.packets(entry)
                } else { XCTAssertEqual(status, 0) }
            }
        }
        XCTAssertEqual(packets, Array(0 ..< 8))
        XCTAssertEqual(replies, 2, "Available range packets must share bounded replies")
    }

    func testFirstPacketDoesNotWaitForBatch() {
        let entry = Service.Entry()
        entry.audioStarted = false
        let decoder = Decoder()
        Service().readAudioBatch(entry, decoder: decoder.pointer) { status, _ in
            XCTAssertEqual(status, 2)
            XCTAssertEqual(self.packets(entry), [0])
        }
        XCTAssertEqual(decoder.position, 1)
    }

    func testRangeReadFlushesBeforeWaitingAndRetainsNextPacket() {
        for terminal in [false, true] {
            let service = Service()
            let entry = Service.Entry()
            let input = Input()
            let reader = MediaDecodeInputReader(input: input, marker: entry.board.baseAddress)
            entry.input = reader
            let decoder = Decoder()
            if terminal { decoder.count = 2; decoder.status = -1 }
            var replies = 0
            var received: [Int64] = []
            input.handler = {
                XCTAssertEqual(replies, 1, "Decoded PCM must reach the client before range I/O can wait")
                XCTAssertEqual(received, [0, 1])
                if terminal { reader.cancel(); return nil }
                return Data([1])
            }
            decoder.before = { index in
                if index == 2 {
                    var byte: UInt8 = 0
                    XCTAssertEqual(reader.read(offset: 0, destination: &byte, count: 1), terminal ? -1 : 1)
                }
            }
            service.readAudioBatch(entry, decoder: decoder.pointer) { status, _ in
                replies += 1
                XCTAssertEqual(status, 2)
                received += self.packets(entry)
            }
            XCTAssertEqual(replies, 1)
            XCTAssertEqual(received, [0, 1])
            XCTAssertNil(reader.willRead)
            decoder.before = { _ in }
            service.readAudioBatch(entry, decoder: decoder.pointer) { status, _ in
                if terminal { XCTAssertEqual(status, -1) }
                else { XCTAssertEqual(status, 2); received += self.packets(entry) }
            }
            XCTAssertEqual(received, terminal ? [0, 1] : Array(0 ..< 8))
        }
    }

    func testBadPacketDoesNotDiscardEarlierPacketsOrReplyTwice() {
        let entry = Service.Entry()
        let decoder = Decoder()
        decoder.largePacket = 2
        var replies = 0
        Service().readAudioBatch(entry, decoder: decoder.pointer) { status, _ in
            replies += 1
            XCTAssertEqual(status, 2)
            XCTAssertEqual(self.packets(entry), [0, 1])
        }
        XCTAssertEqual(replies, 1)
        Service().readAudioBatch(entry, decoder: decoder.pointer) { status, _ in XCTAssertEqual(status, -1) }
    }

    func testFailedFlushCannotPublishThePendingPacketOnAnotherRead() {
        let entry = Service.Entry()
        let input = Input()
        let reader = MediaDecodeInputReader(input: input, marker: entry.board.baseAddress)
        entry.input = reader
        let decoder = Decoder()
        decoder.before = { index in
            if index == 2 {
                var byte: UInt8 = 0
                _ = reader.read(offset: 0, destination: &byte, count: 1)
            }
        }
        ringWriteEnabled = false
        defer { ringWriteEnabled = true }
        let service = Service()
        var replies = 0
        service.readAudioBatch(entry, decoder: decoder.pointer) { status, _ in replies += 1; XCTAssertEqual(status, -1) }
        XCTAssertEqual(replies, 1)
        XCTAssertNil(entry.pendingAudio)
        ringWriteEnabled = true
        service.readAudioBatch(entry, decoder: decoder.pointer) { status, _ in XCTAssertEqual(status, -1) }
    }

    private func packets(_ entry: Service.Entry) -> [Int64] {
        let ring = entry.ring!
        return Data(bytes: ring.baseAddress, count: Int(entry.board.metadata[1])).map(Int64.init)
    }
}
