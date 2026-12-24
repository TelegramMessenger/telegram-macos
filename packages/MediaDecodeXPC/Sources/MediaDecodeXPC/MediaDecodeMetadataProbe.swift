import Foundation
import MediaDecodeValidation

public enum MediaDecodeMetadataProbe {
    public static func assetURL(fileExtension: String, snapshot: (String) -> URL?) -> URL {
        let ext = fileExtension.utf8.allSatisfy({ (48 ... 57).contains($0) || (97 ... 122).contains($0) }) ? fileExtension : ""
        return snapshot(ext) ?? URL(string: "tgmedia://local/media." + ext)!
    }

    public static func facts(duration: Double, audio: (duration: Double, start: Double)?, video: (size: CGSize, frameRate: Double)?) -> [Int64]? {
        facts(duration: duration, audio: audio, track: video.map { (Double(abs($0.size.width)), Double(abs($0.size.height)), $0.frameRate) })
    }

    public static func facts(duration: Double, audio: (duration: Double, start: Double)?, track: (width: Double, height: Double, frameRate: Double)?) -> [Int64]? {
        let numbers: [Double] = [duration, audio?.duration ?? 0, audio?.start ?? 0, track?.width ?? 0, track?.height ?? 0, track?.frameRate ?? 0, 0]
        guard numbers.allSatisfy({ $0.isFinite && abs($0) <= Double(MediaDecodeLimits.maximumTimeSeconds) }) else { return nil }
        return numbers.map(MediaDecodeWire.word) + [track == nil ? 0 : 1, audio == nil ? 0 : 1]
    }

    public static func boundedText(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        guard value.utf8.count > MediaDecodeLimits.maximumMetadataStringBytes else { return value }
        var end = value.startIndex
        var bytes = 0
        while end < value.endIndex {
            let next = value.index(after: end)
            let count = value[end ..< next].utf8.count
            guard bytes + count <= MediaDecodeLimits.maximumMetadataStringBytes else { break }
            bytes += count
            end = next
        }
        return end == value.startIndex ? nil : String(value[..<end])
    }
}
