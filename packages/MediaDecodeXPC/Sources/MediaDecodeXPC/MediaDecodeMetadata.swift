import Foundation
import Darwin

public struct MediaDecodeMetadata {
    public let duration: Double
    public let audioDuration: Double

    init?(wire: Data, title: String?, performer: String?) {
        guard let values = MediaDecodeWire.decode(wire, count: 9),
              title.map({ $0.utf8.count <= 4096 }) ?? true,
              performer.map({ $0.utf8.count <= 4096 }) ?? true else { return nil }
        let numbers = values.prefix(7).map { Double(bitPattern: UInt64(bitPattern: $0)) }
        guard numbers.allSatisfy({ $0.isFinite && abs($0) <= Double(MediaDecodeLimits.maximumTimeSeconds) }),
              numbers[0] >= 0, numbers[1] >= 0, numbers[3] >= 0, numbers[4] >= 0,
              numbers[3] <= 32768, numbers[4] <= 32768, (0 ... 1000).contains(numbers[5]),
              (0 ... 1).contains(values[7]), (0 ... 1).contains(values[8]) else { return nil }
        self.duration = numbers[0]
        self.audioDuration = numbers[1]
    }
}

final class MediaDecodeMetadataCache {
    private let lock = NSLock()
    private let maximumCount: Int
    private var values: [String: MediaDecodeMetadata] = [:]
    private var order: [String] = []

    init(maximumCount: Int = 32) { self.maximumCount = min(32, max(1, maximumCount)) }

    func key(_ path: String) -> String? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return "\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)"
    }

    func lookup(_ path: String) -> (key: String?, value: MediaDecodeMetadata?) {
        guard let key = key(path) else { return (nil, nil) }
        lock.lock(); defer { lock.unlock() }
        return (key, values[key])
    }

    func store(_ value: MediaDecodeMetadata, key: String) {
        lock.lock(); defer { lock.unlock() }
        if values[key] == nil { order.append(key) }
        values[key] = value
        while order.count > maximumCount { values.removeValue(forKey: order.removeFirst()) }
    }
}
