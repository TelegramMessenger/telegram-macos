import Foundation
import PlatformServices

public struct MediaDecodeFiles: PlatformMediaFiles {
    private static let largestSide = CGFloat(MediaDecodeLimits.maximumPictureSide)
    public static var current: PlatformMediaFiles { Platform.current.mediaFiles ?? MediaDecodeFiles() }
    private let client: MediaDecodeClient

    public init(client: MediaDecodeClient = .shared) { self.client = client }

    public func audio(path: String) -> PlatformAudioFile {
        guard let facts = metadata(path) else { return PlatformAudioFile() }
        return PlatformAudioFile(duration: facts.duration, title: facts.title ?? "", performer: facts.performer ?? "")
    }

    public func artwork(path: String) -> Data? { MediaDecodeWait.value { client.artwork(path: target(path), completion: $0) } }

    public func video(path: String) -> PlatformVideoFile? {
        guard let facts = metadata(path), facts.hasVideo, facts.width >= 1, facts.height >= 1 else { return nil }
        return PlatformVideoFile(duration: facts.duration, size: CGSize(width: CGFloat(Int(facts.width)), height: CGFloat(Int(facts.height))), hasAudio: facts.hasAudio)
    }

    public func firstFrame(path: String, maximumSize: CGSize) -> PlatformImage? {
        func side(_ length: CGFloat) -> CGFloat { length >= 1 && length < Self.largestSide ? length.rounded(.down) : Self.largestSide }
        guard let file = MediaDecodeFile(path: target(path)) else { return nil }
        let limit = CGSize(width: side(maximumSize.width), height: side(maximumSize.height)), input = MediaDecodeChunkInput(file)
        let first = MediaDecodeWait.value { client.firstFrame(input: input, size: file.size, identity: file.key, maximumSize: limit, completion: $0) }
        return first?.image
    }

    private func metadata(_ path: String) -> MediaDecodeMetadata? { MediaDecodeWait.value { client.metadata(path: target(path), completion: $0) } }
    private func target(_ path: String) -> String { URL(fileURLWithPath: path).followingLinks.path }
}

enum MediaDecodeWait {
    private static let patience: TimeInterval = 60
    private static let pause: TimeInterval = 0.01

    static func wait<Value>(until end: Double = PlatformClock.now + patience, unless isCancelled: (() -> Bool)? = nil, _ start: (@escaping (Value) -> Void) -> Void) -> Value? {
        let answered = DispatchSemaphore(value: 0), lock = NSLock(), isOver = { isCancelled?() == true || PlatformClock.now >= end }
        var result: Value?
        if isOver() { return nil }
        start { value in
            lock.withLock { result = value }
            answered.signal()
        }
        while !isOver() {
            if answered.wait(timeout: .now() + (isCancelled == nil ? end - PlatformClock.now : pause)) == .success { return lock.withLock { result } }
        }
        return nil
    }

    static func result<Value>(until end: Double = PlatformClock.now + patience, unless isCancelled: (() -> Bool)? = nil, _ start: (@escaping (Result<Value, MediaDecodeError>) -> Void) -> Void) -> Result<Value, MediaDecodeError> {
        while true {
            let result = wait(until: end, unless: isCancelled, start) ?? .failure(.unavailable)
            guard case .failure(.busy) = result, PlatformClock.now < end else { return result }
            Thread.sleep(forTimeInterval: pause)
        }
    }

    static func value<Value>(unless isCancelled: (() -> Bool)? = nil, _ start: (@escaping (Result<Value, MediaDecodeError>) -> Void) -> Void) -> Value? { try? result(unless: isCancelled, start).get() }
}

final class MediaDecodeChunkInput: MediaDecodeInputSource {
    private let size: Int64
    private let queue: DispatchQueue
    private let chunk: (Int64, Int) -> Data?

    init(size: Int64, label: String, read: @escaping (Int64, Int) -> Data?) {
        (self.size, queue, chunk) = (size, DispatchQueue(label: label, qos: .userInitiated), read)
    }

    convenience init(_ file: MediaDecodeFile) {
        self.init(size: file.size, label: "org.telegram.MediaDecode.editing-input") { file.readChunk(at: $0, count: $1) }
    }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        queue.async { [size, chunk] in
            guard offset >= 0, offset <= size, count > 0, count <= MediaDecodeNeed.maximumBytes else { return reply(nil) }
            let length = Int(min(Int64(count), size - offset))
            guard length > 0 else { return reply(Data()) }
            reply(chunk(offset, length).flatMap { $0.count <= length ? $0 : nil })
        }
    }
}
