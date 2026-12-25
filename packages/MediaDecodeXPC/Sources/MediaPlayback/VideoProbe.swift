import Foundation
import PlatformServices

public struct VideoPreview {
    private static let maximumJPEGBytes = 128 << 10
    static let maximumReplyBytes = 56 + maximumJPEGBytes

    public let width: Int32
    public let height: Int32
    public let duration: Double
    public let streamable: Bool
    public let thumbnailWidth: Int32
    public let thumbnailHeight: Int32
    public let jpeg: Data

    init?(_ reader: PlaybackReader) {
        var reader = reader
        guard let words = reader.words(6), (1 ... 4096).contains(words[0]), (1 ... 4096).contains(words[1]),
              (1 ... 604_800_000_000).contains(words[2]), words[3] <= 1, reader.rest.count <= Self.maximumJPEGBytes,
              reader.rest.starts(with: [0xff, 0xd8, 0xff]), reader.rest.suffix(2).elementsEqual([0xff, 0xd9]) else { return nil }
        let edge = max(320, words[0], words[1])
        guard words[4] == max(1, words[0] * 320 / edge), words[5] == max(1, words[1] * 320 / edge) else { return nil }
        (width, height, duration, streamable) = (Int32(words[0]), Int32(words[1]), Double(words[2]) / 1_000_000, words[3] == 1)
        (thumbnailWidth, thumbnailHeight, jpeg) = (Int32(words[4]), Int32(words[5]), Data(reader.rest))
    }
}

public final class VideoProbe {
    static let fileSizes: ClosedRange<Int64> = 1 ... 4 << 30

    private let lock = NSLock()
    private var pending: IsolatedRequestHandle?
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool { lock.withLock { cancelled } }

    public func cancel() {
        let request = lock.withLock {
            cancelled = true
            return pending
        }
        request?.cancel()
    }

    public func inspect(_ url: URL, size: Int64, service: IsolatedService) -> VideoPreview? {
        guard Self.fileSizes.contains(size), let file = try? FileHandle(forReadingFrom: url) else { return nil }
        let id = Int64.random(in: 1 ... .max), deadline = ProcessInfo.processInfo.systemUptime + 10
        var submitted = false
        defer {
            try? file.close()
            if submitted { service.submit(.mediaPlayback, payload: PlaybackRequest(.close, id).body, timeout: 10) { _ in } }
        }
        func ask(_ request: PlaybackRequest) -> PlaybackReply? {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return nil }
            let done = DispatchSemaphore(value: 0)
            var reply: Data?
            let started = lock.withLock {
                guard !cancelled else { return false }
                pending = service.submit(.mediaPlayback, payload: request.body, timeout: remaining) {
                    reply = try? $0.get()
                    done.signal()
                }
                return true
            }
            guard started else { return nil }
            submitted = true
            done.wait()
            guard lock.withLock({ pending = nil; return !cancelled }), let reply, reply.count <= VideoPreview.maximumReplyBytes else { return nil }
            return PlaybackReply(reply)
        }
        let probe = PlaybackRequest(.probe, id, [size])
        var budget = 24 << 20
        for _ in 0 ..< 20 {
            switch ask(probe) {
            case let .done(reader): return VideoPreview(reader)
            case let .missing(range):
                guard range.upperBound <= size, range.count <= budget, (try? file.seek(toOffset: UInt64(range.lowerBound))) != nil,
                      let bytes = try? file.read(upToCount: range.count), bytes.count == range.count,
                      case let .done(ack) = ask(PlaybackRequest(.provide, id, [range.lowerBound], bytes: bytes)), ack.rest.isEmpty else { return nil }
                budget -= range.count
            case nil: return nil
            }
        }
        return nil
    }
}
