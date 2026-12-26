import Foundation
import MediaDecodeValidation
import PlatformServices

public struct MediaDecodeMetadata: Equatable {
    public let duration: Double
    public let audioDuration: Double
    public let hasVideo: Bool
    public let title: String?
    public let performer: String?
    public let hasAudio: Bool
    public let width, height: Double

    public init(duration: Double, audioDuration: Double = 0, hasVideo: Bool = false, title: String? = nil, performer: String? = nil, hasAudio: Bool = false, size: (width: Double, height: Double) = (0, 0)) {
        (self.duration, self.hasAudio, width, height) = (duration, hasAudio, size.width, size.height)
        self.audioDuration = audioDuration
        self.hasVideo = hasVideo
        self.title = title.flatMap { $0.isEmpty ? nil : $0 }
        self.performer = performer.flatMap { $0.isEmpty ? nil : $0 }
    }

    init?(values: [Int64], title: String? = nil, performer: String? = nil) {
        guard values.count == 9,
              (title?.utf8.count ?? 0) <= MediaDecodeLimits.maximumMetadataStringBytes,
              (performer?.utf8.count ?? 0) <= MediaDecodeLimits.maximumMetadataStringBytes else { return nil }
        let numbers = values.prefix(7).map(MediaDecodeWire.double)
        guard numbers.allSatisfy({ $0.isFinite && abs($0) <= Double(MediaDecodeLimits.maximumTimeSeconds) }),
              numbers[0] >= 0, numbers[1] >= 0, numbers[3] >= 0, numbers[4] >= 0,
              numbers[3] <= 32768, numbers[4] <= 32768, (0 ... 1000).contains(numbers[5]),
              (0 ... 1).contains(values[7]), (0 ... 1).contains(values[8]) else { return nil }
        self.init(duration: numbers[0], audioDuration: numbers[1], hasVideo: values[7] == 1, title: title, performer: performer, hasAudio: values[8] == 1, size: (numbers[3], numbers[4]))
    }
}

final class MediaDecodeMetadataCache {
    private let lock = NSLock()
    private let maximumCount: Int
    private var values: [String: MediaDecodeMetadata] = [:]
    private var order: [String] = []

    init(maximumCount: Int = 32) { self.maximumCount = min(32, max(1, maximumCount)) }

    func key(_ path: String) -> String? {
        Platform.current.regularFiles.openReadOnlyWithIdentity(path, maximumBytes: MediaDecodeLimits.maximumInputBytes)?.identity
    }

    func lookup(_ path: String) -> (key: String?, value: MediaDecodeMetadata?) {
        guard let key = key(path) else { return (nil, nil) }
        return lock.withLock { (key, values[key]) }
    }

    func store(_ value: MediaDecodeMetadata, key: String) {
        lock.withLock {
            if values[key] == nil { order.append(key) }
            values[key] = value
            while order.count > maximumCount { values.removeValue(forKey: order.removeFirst()) }
        }
    }
}
