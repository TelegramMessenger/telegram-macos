import Foundation

package enum LottieFrameCodec {
    package static var format: String {
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 10.14.4, *) { return "pixels" }
        #endif
        return "raw"
    }

    package static func encode(_ frame: [UInt8], frameSize: Int) -> Data? {
        guard frameSize > 1, frame.count >= frameSize else { return nil }
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 10.14.4, *), frameSize & 3 == 0, frameSize <= Int(Int32.max) {
            let source = ContiguousArray(frame)
            let stored = LottiePixelStream.encode(Span<UInt32>(viewing: source.span.extracting(0 ..< frameSize).bytes))
            if stored.count < frameSize { return Data(stored) }
        }
        #endif
        return Data(frame[0 ..< frameSize])
    }

    package static func decode(_ stored: [UInt8], count: Int, frameSize: Int, into destination: inout [UInt8]) -> Bool {
        guard frameSize > 1, count > 0, count <= frameSize, stored.count >= count, destination.count == frameSize else { return false }
        if count == frameSize {
            destination.replaceSubrange(0 ..< frameSize, with: stored[0 ..< frameSize])
            return true
        }
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 10.14.4, *), frameSize & 3 == 0 {
            let source = ContiguousArray(stored)
            var target = ContiguousArray(destination)
            destination = []
            let decoded = decode(source.span.extracting(0 ..< count).bytes, into: &target)
            destination = Array(target)
            return decoded
        }
        #endif
        return false
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 10.14.4, *)
    private static func decode(_ stream: RawSpan, into target: inout ContiguousArray<UInt8>) -> Bool {
        var span = target.mutableSpan
        var bytes = span.mutableBytes
        var pixels = MutableSpan<UInt32>(mutating: &bytes)
        return LottiePixelStream.decode(stream, into: &pixels)
    }
    #endif
}
