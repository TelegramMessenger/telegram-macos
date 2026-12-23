import AVFoundation
import Foundation
import MediaDecodeXPC

enum MediaDecodeMetadataProbe {
    struct Result {
        let values: [Int64]
        let title: String?
        let performer: String?
    }

    static func read(file: FileHandle, fileExtension: String, snapshot: Bool = true) -> Result? {
        guard let input = MediaDecodeThumbnailInput(file: file, snapshot: snapshot) else { return nil }
        let asset = input.asset(fileExtension: fileExtension)
        return withExtendedLifetime(input) {
            let video = asset.tracks(withMediaType: .video).first
            let audio = asset.tracks(withMediaType: .audio).first
            let size = video.map { $0.naturalSize.applying($0.preferredTransform) } ?? .zero
            let numbers = [asset.duration.seconds, audio?.timeRange.duration.seconds ?? 0, audio?.timeRange.start.seconds ?? 0,
                           Double(abs(size.width)), Double(abs(size.height)), Double(video?.nominalFrameRate ?? 0), 0]
            guard numbers.allSatisfy({ $0.isFinite && abs($0) <= Double(MediaDecodeLimits.maximumTimeSeconds) }) else { return nil }
            let metadata = asset.commonMetadata
            let title = boundedText(AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierTitle).compactMap(\.stringValue).first { !$0.isEmpty })
            let performer = boundedText(AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtist).compactMap(\.stringValue).first { !$0.isEmpty })
            return Result(values: numbers.map(MediaDecodeWire.word) + [video == nil ? 0 : 1, audio == nil ? 0 : 1], title: title, performer: performer)
        }
    }

    static func boundedText(_ value: String?) -> String? {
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
