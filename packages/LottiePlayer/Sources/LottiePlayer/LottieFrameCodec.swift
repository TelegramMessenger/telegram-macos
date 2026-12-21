import Foundation
import Compression

enum LottieFrameCodec {
    static let encodeScratchSize = compression_encode_scratch_buffer_size(COMPRESSION_LZFSE)
    static let decodeScratchSize = compression_decode_scratch_buffer_size(COMPRESSION_LZFSE)

    static func encode(_ frame: [UInt8], frameSize: Int, into destination: inout [UInt8], scratch: inout [UInt8]) -> Data? {
        guard frameSize > 1, frame.count >= frameSize, destination.count >= frameSize - 1, scratch.count >= encodeScratchSize else {
            return nil
        }
        let length = compression_encode_buffer(&destination, frameSize - 1, frame, frameSize, &scratch, COMPRESSION_LZFSE)
        if length > 0, length < frameSize {
            return Data(destination[0 ..< length])
        }
        return Data(frame[0 ..< frameSize])
    }

    static func decode(_ stored: [UInt8], count storedCount: Int, frameSize: Int, into destination: inout [UInt8], scratch: inout [UInt8]) -> Bool {
        guard frameSize > 1, storedCount > 0, storedCount <= frameSize, stored.count >= storedCount, destination.count >= frameSize, scratch.count >= decodeScratchSize else {
            return false
        }
        if storedCount == frameSize {
            destination.replaceSubrange(0 ..< frameSize, with: stored[0 ..< frameSize])
            return true
        }
        let decoded = compression_decode_buffer(&destination, frameSize, stored, storedCount, &scratch, COMPRESSION_LZFSE)
        return decoded == frameSize
    }
}
