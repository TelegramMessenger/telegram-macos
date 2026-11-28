import Foundation
import CoreMedia
import MediaDecodeXPC
import MediaDecodeFFmpeg
import MediaDecodeTransport

final class IOSurface {
    let allocationSize = Int(MDRingSize(MediaDecodeXPC.MediaDecodeLimits.audioCapacity))
    let baseAddress: UnsafeMutableRawPointer
    var metadata: [Int64] = []

    init() {
        baseAddress = UnsafeMutableRawPointer.allocate(byteCount: allocationSize, alignment: 64)
        precondition(MDRingInitialize(baseAddress, allocationSize, MediaDecodeXPC.MediaDecodeLimits.audioCapacity))
    }

    deinit { baseAddress.deallocate() }
}

enum MediaDecodeLimits {
    static let audioCapacity = MediaDecodeXPC.MediaDecodeLimits.audioCapacity
    static func writeMetadata(_ values: [Int64], board: IOSurface, slot: Int32) -> Bool {
        board.metadata = values
        return true
    }
}

final class MediaDecodeWatchdog {
    static let shared = MediaDecodeWatchdog()
    func suspend(marker: UnsafeMutableRawPointer) {}
    func resume(marker: UnsafeMutableRawPointer) {}
}

MEDIA_LAB_INPUT_READER

final class MediaLabServiceBatch {
    final class Entry {
        let ring: IOSurface? = IOSurface()
        let board = IOSurface()
        let slot: Int32 = 0
        let batchAudio: Bool
        var audioStarted = false
        var preparedAudio: (data: Data, count: Int, ended: Bool)?
        var pendingAudio: MediaDecodeAudioRecord?
        var audioEnd: Int32?
        var input: MediaDecodeInputReader?

        init(batchAudio: Bool) { self.batchAudio = batchAudio }
    }
