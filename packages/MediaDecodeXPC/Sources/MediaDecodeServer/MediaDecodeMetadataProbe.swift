import AVFoundation
import Foundation
import MediaDecodeXPC

enum MediaDecodeMetadataProbe {
    static func read(file: FileHandle, fileExtension: String) -> [Int64]? {
        guard let input = MediaDecodeThumbnailInput(file: file) else { return nil }
        let asset = input.asset(fileExtension: fileExtension)
        return withExtendedLifetime(input) {
            let video = asset.tracks(withMediaType: .video).first
            let audio = asset.tracks(withMediaType: .audio).first
            let size = video.map { $0.naturalSize.applying($0.preferredTransform) } ?? .zero
            let numbers = [asset.duration.seconds, audio?.timeRange.duration.seconds ?? 0, audio?.timeRange.start.seconds ?? 0,
                           Double(abs(size.width)), Double(abs(size.height)), Double(video?.nominalFrameRate ?? 0), 0]
            guard numbers.allSatisfy({ $0.isFinite && abs($0) <= Double(MediaDecodeLimits.maximumTimeSeconds) }) else { return nil }
            return numbers.map(MediaDecodeWire.word) + [video == nil ? 0 : 1, audio == nil ? 0 : 1]
        }
    }
}
