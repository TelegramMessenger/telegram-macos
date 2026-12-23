import Foundation

package struct WebmExportReader {
    package enum Frame: Equatable {
        case pixels([UInt8], fromCache: Bool)
        case end
        case unavailable
    }

    package let fps: Int
    private var decode: (() -> Frame)?

    package init<Sample>(layout: WebmFrameLayout, fps: Int, read: @escaping () -> Sample?,
                         convert: @escaping (Sample, Int, Int, Int) -> Data?) {
        self.fps = min(30, fps)
        decode = {
            guard let sample = read() else { return .end }
            guard let pixels = layout.pixels({ convert(sample, $0, $1, $2) }) else { return .unavailable }
            return .pixels(pixels, fromCache: false)
        }
    }

    package func frame(cached: [UInt8]?, finished: @autoclosure () -> Bool) -> Frame {
        if let cached { return .pixels(cached, fromCache: true) }
        if finished() { return .end }
        return decode?() ?? .unavailable
    }

    package mutating func releaseDecoder() { decode = nil }
}
