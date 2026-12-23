import Foundation

public struct MediaDecodeTiming {
    public struct Track {
        public let start: Double
        public let duration: Double
    }

    public let audio: Track?
    public let video: Track?
    public let videoCodecName: String?
    public static let codecNames = ["", "mpeg4", "h264", "hevc", "av1", "vp9", "vp8"]

    public init?(values: [Int64]) {
        guard values.count == 7, (0 ... 1).contains(values[0]), (0 ... 1).contains(values[3]),
              values[0] + values[3] > 0, values[6] >= 0, values[6] < Self.codecNames.count else { return nil }
        let times = [values[1], values[2], values[4], values[5]].map(MediaDecodeWire.double)
        let (audioStart, audioDuration, videoStart, videoDuration) = (times[0], times[1], times[2], times[3])
        guard times.allSatisfy(\.isFinite), audioDuration >= 0, videoDuration >= 0 else { return nil }
        audio = values[0] == 1 ? Track(start: audioStart, duration: audioDuration) : nil
        video = values[3] == 1 ? Track(start: videoStart, duration: videoDuration) : nil
        videoCodecName = values[6] > 0 ? Self.codecNames[Int(values[6])] : nil
    }
}
