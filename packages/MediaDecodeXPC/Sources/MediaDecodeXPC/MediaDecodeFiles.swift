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
        let limit = CGSize(width: side(maximumSize.width), height: side(maximumSize.height)), input = MediaDecodeFileInput(file)
        let first = MediaDecodeWait.value { client.firstFrame(input: input, size: file.size, identity: file.key, maximumSize: limit, completion: $0) }
        return first?.image
    }

    private func metadata(_ path: String) -> MediaDecodeMetadata? { MediaDecodeWait.value { client.metadata(path: target(path), completion: $0) } }
    private func target(_ path: String) -> String { URL(fileURLWithPath: path).followingLinks.path }
}

enum MediaDecodeWait {
    private static let patience: TimeInterval = 60
    private static let pause: TimeInterval = 0.01

    static func wait<Value>(_ start: (@escaping (Value) -> Void) -> Void) -> Value? {
        let answered = DispatchSemaphore(value: 0), lock = NSLock()
        var result: Value?
        start { value in
            lock.withLock { result = value }
            answered.signal()
        }
        return answered.wait(timeout: .now() + patience) == .success ? lock.withLock { result } : nil
    }

    static func result<Value>(_ start: (@escaping (Result<Value, MediaDecodeError>) -> Void) -> Void) -> Result<Value, MediaDecodeError> {
        let deadline = ProcessInfo.processInfo.systemUptime + patience
        while true {
            let result = wait(start) ?? .failure(.unavailable)
            guard case .failure(.busy) = result, ProcessInfo.processInfo.systemUptime < deadline else { return result }
            Thread.sleep(forTimeInterval: pause)
        }
    }

    static func value<Value>(_ start: (@escaping (Result<Value, MediaDecodeError>) -> Void) -> Void) -> Value? { try? result(start).get() }
}

final class MediaDecodeFileInput: MediaDecodeInputSource {
    private let file: MediaDecodeFile
    private let queue = DispatchQueue(label: "org.telegram.MediaDecode.editing-input", qos: .userInitiated)

    init(_ file: MediaDecodeFile) { self.file = file }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        queue.async { [file] in
            guard offset >= 0, offset <= file.size, count > 0, count <= MediaDecodeNeed.maximumBytes else { return reply(nil) }
            let length = Int(min(Int64(count), file.size - offset))
            guard length > 0 else { return reply(Data()) }
            var bytes = [UInt8](repeating: 0, count: length)
            let read = Platform.current.regularFiles.readChunk(file.handle, at: offset, count: length, into: &bytes)
            reply(read.flatMap { (0 ... length).contains($0) ? Data(bytes.prefix($0)) : nil })
        }
    }
}
