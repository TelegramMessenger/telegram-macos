import Foundation
import TelegramRust

package enum LottieFrameCodec {
    package static let format = "pixels"

    package static func encode(_ frame: [UInt8], frameSize: Int) -> Data? {
        guard frameSize > 1, frame.count >= frameSize else { return nil }
        guard let bytes = telegram_sticker_encode(UInt64(frameSize), frame, frameSize).bytes else { return nil }
        return Data(bytes)
    }

    package static func decode(_ stored: [UInt8], count: Int, frameSize: Int, into destination: inout [UInt8]) -> Bool {
        guard frameSize > 1, count > 0, count <= frameSize, stored.count >= count, destination.count == frameSize else { return false }
        if count == frameSize {
            destination.replaceSubrange(0 ..< frameSize, with: stored[0 ..< frameSize])
            return true
        }
        return telegram_sticker_decode(0, stored, count, &destination, frameSize) == TELEGRAM_RUST_DONE
    }
}
