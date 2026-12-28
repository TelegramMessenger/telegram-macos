import Foundation
import TelegramRust

struct H264Units {
    private let stream: Data
    init(_ stream: Data) { self.stream = stream }
    var decoderConfiguration: Data? {
        guard !stream.isEmpty else { return nil }
        return telegram_h264_configuration(0, Array(stream), stream.count).bytes.map { Data($0) }
    }
    var sample: Data? {
        if stream.isEmpty { return Data() }
        return telegram_h264_sample(0, Array(stream), stream.count).bytes.map { Data($0) }
    }
}
