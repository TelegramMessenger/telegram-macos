import Foundation
import Compression

enum LottieFrameCodec {
    static let encodeScratchSize = compression_encode_scratch_buffer_size(COMPRESSION_LZFSE)
    static let decodeScratchSize = compression_decode_scratch_buffer_size(COMPRESSION_LZFSE)

    static func encode(_ frame: UnsafePointer<UInt8>, frameSize: Int, into destination: UnsafeMutablePointer<UInt8>, scratch: UnsafeMutableRawPointer?) -> Data? {
        guard frameSize > 1 else {
            return nil
        }
        let length = compression_encode_buffer(destination, frameSize - 1, frame, frameSize, scratch, COMPRESSION_LZFSE)
        if length > 0, length < frameSize {
            return Data(bytes: destination, count: length)
        }
        return Data(bytes: frame, count: frameSize)
    }

    static func decode(_ stored: UnsafeRawBufferPointer, frameSize: Int, into destination: UnsafeMutablePointer<UInt8>, scratch: UnsafeMutableRawPointer?) -> Bool {
        guard frameSize > 1, let base = stored.baseAddress, stored.count > 0, stored.count <= frameSize else {
            return false
        }
        if stored.count == frameSize {
            memcpy(destination, base, frameSize)
            return true
        }
        let decoded = compression_decode_buffer(destination, frameSize, base.assumingMemoryBound(to: UInt8.self), stored.count, scratch, COMPRESSION_LZFSE)
        return decoded == frameSize
    }
}
