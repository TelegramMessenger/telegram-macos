import Foundation
import Darwin
import CommonCrypto
import CoreMedia
import CoreVideo
import CoreImage
import Postbox
import SwiftSignalKit
import TelegramCore
import MediaDecodeXPC

public final class IsolatedMediaFileInput: NSObject, MediaDecodeInputXPC {
    public static let maximumRead = 512 * 1024
    private let queue = DispatchQueue(label: "org.telegram.media.file-input", qos: .userInitiated)
    private let reader: MediaBoxFileReader
    public let size: Int64
    public let identity: String

    public init?(path: String, cancellation: MediaDecodeOpenCancellation? = nil) {
        var info = stat()
        guard cancellation?.isCancelled != true, lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let reader = MediaBoxContent.reader(path: path), reader.contentSize > 0 else { return nil }
        let key = IsolatedMediaIdentityCache.Key(info)
        guard let identity = IsolatedMediaIdentityCache.shared.identity(key, size: reader.contentSize) ?? Self.contentIdentity(reader: reader, path: path, key: key, cancellation: cancellation) else { return nil }
        self.reader = reader
        self.size = reader.contentSize
        self.identity = identity
    }

    private static func contentIdentity(reader: MediaBoxFileReader, path: String, key: IsolatedMediaIdentityCache.Key, cancellation: MediaDecodeOpenCancellation?) -> String? {
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        var bytes = [UInt8](repeating: 0, count: Int(min(reader.contentSize, Int64(maximumRead))))
        var offset: Int64 = 0
        while offset < reader.contentSize {
            guard cancellation?.isCancelled != true else { return nil }
            let count = Int(min(Int64(bytes.count), reader.contentSize - offset))
            let read = bytes.withUnsafeMutableBytes { reader.read($0.baseAddress!, count: count, at: offset) }
            guard read > 0, read <= count else { return nil }
            bytes.withUnsafeBytes { _ = CC_SHA256_Update(&context, $0.baseAddress, CC_LONG(read)) }
            offset += Int64(read)
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        let alphabet = Array("0123456789abcdef".utf8)
        let identity = "content:" + String(decoding: digest.flatMap { [alphabet[Int($0 >> 4)], alphabet[Int($0 & 15)]] }, as: UTF8.self)
        var current = stat()
        if lstat(path, &current) == 0, IsolatedMediaIdentityCache.Key(current) == key {
            IsolatedMediaIdentityCache.shared.store(key, size: reader.contentSize, identity: identity)
        }
        return identity
    }

    public func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        guard offset >= 0, offset <= size, count > 0, count <= Self.maximumRead else { reply(nil); return }
        queue.async {
            let count = Int(min(Int64(count), self.size - offset))
            if count == 0 { reply(Data()); return }
            var data = Data(count: count)
            let read = data.withUnsafeMutableBytes { self.reader.read($0.baseAddress!, count: count, at: offset) }
            guard read >= 0, read <= count else { reply(nil); return }
            data.count = read
            reply(data)
        }
    }
}

final class IsolatedMediaIdentityCache {
    struct Key: Hashable {
        let device: Int64
        let inode: UInt64
        let size: Int64
        let modified: [Int64]
        let changed: [Int64]

        init(_ info: stat) {
            device = Int64(info.st_dev)
            inode = UInt64(info.st_ino)
            size = Int64(info.st_size)
            modified = [Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec)]
            changed = [Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)]
        }
    }

    static let shared = IsolatedMediaIdentityCache(capacity: 64)

    private let lock = NSLock()
    private let capacity: Int
    private var values: [Key: (size: Int64, identity: String)] = [:]
    private var order: [Key] = []

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    func identity(_ key: Key, size: Int64) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let value = values[key], value.size == size else { return nil }
        if let index = order.firstIndex(of: key) { order.remove(at: index) }
        order.append(key)
        return value.identity
    }

    func store(_ key: Key, size: Int64, identity: String) {
        lock.lock(); defer { lock.unlock() }
        if let index = order.firstIndex(of: key) { order.remove(at: index) }
        values[key] = (size, identity)
        order.append(key)
        while order.count > capacity { values.removeValue(forKey: order.removeFirst()) }
    }
}

final class IsolatedMediaThumbnailInput: NSObject, MediaDecodeInputXPC {
    private let queue = DispatchQueue(label: "org.telegram.media.thumbnail-input", qos: .userInitiated)
    private let reader: MediaBoxFileReader
    private let cancelled: () -> Bool
    private let isCurrent: () -> Bool
    private let prefix: Data?
    let size: Int64
    let identity: String
    let resourceIdentity: String?

    init?(path: String, identity: String?, cancelled: @escaping () -> Bool, cloneFile: (Int32, String) -> Bool = { descriptor, path in path.withCString { fclonefileat(descriptor, AT_FDCWD, $0, 0) } == 0 }) {
        guard !cancelled() else { return nil }
        let descriptor = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { return nil }
        let snapshot = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(".thumbnail-" + UUID().uuidString).path
        let cloned = cloneFile(descriptor, snapshot)
        defer { if cloned { unlink(snapshot) } }
        func signature(_ value: stat) -> [Int64] {
            [Int64(value.st_dev), Int64(value.st_ino), value.st_size, Int64(value.st_mtimespec.tv_sec), Int64(value.st_mtimespec.tv_nsec), Int64(value.st_ctimespec.tv_sec), Int64(value.st_ctimespec.tv_nsec)]
        }
        let expected = signature(info)
        let isCurrent: () -> Bool = {
            if cloned { return true }
            var current = stat()
            return lstat(path, &current) == 0 && signature(current) == expected
        }
        guard !cancelled(), let reader = MediaBoxContent.reader(path: cloned ? snapshot : path), reader.contentSize > 0, isCurrent() else { return nil }
        self.isCurrent = isCurrent
        self.reader = reader
        self.size = reader.contentSize
        self.cancelled = cancelled
        self.resourceIdentity = identity.map { "thumbnail-resource:" + $0 }
        do {
            var data = Data(count: Int(min(65536, size)))
            let read = data.withUnsafeMutableBytes { reader.read($0.baseAddress!, count: $0.count, at: 0) }
            guard read == data.count, !cancelled(), isCurrent() else { return nil }
            self.prefix = data
            var tail = size <= 65536 ? data : Data(count: 65536)
            let tailRead = size <= 65536 ? tail.count : tail.withUnsafeMutableBytes { reader.read($0.baseAddress!, count: $0.count, at: reader.contentSize - Int64($0.count)) }
            guard tailRead == tail.count, !cancelled(), isCurrent() else { return nil }
            data.append(tail)
            var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG($0.count), &digest) }
            let alphabet = Array("0123456789abcdef".utf8)
            self.identity = "thumbnail-content:" + String(decoding: digest.flatMap { [alphabet[Int($0 >> 4)], alphabet[Int($0 & 15)]] }, as: UTF8.self)
        }
    }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        guard offset >= 0, offset <= size, count > 0, count <= 512 * 1024 else { reply(nil); return }
        queue.async {
            guard !self.cancelled(), self.isCurrent() else { reply(nil); return }
            let count = Int(min(Int64(count), self.size - offset))
            if count == 0 { reply(Data()); return }
            if let prefix = self.prefix, offset <= prefix.count, count <= prefix.count - Int(offset) {
                reply(prefix.subdata(in: Int(offset) ..< Int(offset) + count))
                return
            }
            var data = Data(count: count)
            let read = data.withUnsafeMutableBytes { self.reader.read($0.baseAddress!, count: count, at: offset) }
            guard read == count, !self.cancelled(), self.isCurrent() else { reply(nil); return }
            reply(data)
        }
    }
}

public final class IsolatedMediaResourceInput: NSObject, MediaDecodeInputXPC, MediaDecodeInputLifecycle {
    private final class Read {
        let range: Range<Int64>
        let reply: (Data?) -> Void
        let subscription = MetaDisposable()
        let fetch = MetaDisposable()
        var ownsFetch = false

        init(range: Range<Int64>, reply: @escaping (Data?) -> Void) {
            self.range = range
            self.reply = reply
        }
    }

    private let queue = Queue(name: "org.telegram.media.resource-input")
    private let postbox: Postbox
    private let reference: MediaResourceReference
    private let location: MediaResourceUserLocation
    private let contentType: MediaResourceUserContentType
    private let fetchAutomatically: Bool
    private var requests: [UUID: Read] = [:]
    private let keep = MetaDisposable()
    private let readAhead = MetaDisposable()
    private var readAheadRange: Range<Int64>?
    private var activeReadAhead: UUID?
    private static let readAheadBytes: Int64 = 4 * 1024 * 1024
    private var cancelled = false
    public let size: Int64
    public let identity: String

    public init(postbox: Postbox, reference: MediaResourceReference, size: Int64, location: MediaResourceUserLocation, contentType: MediaResourceUserContentType, fetchAutomatically: Bool) {
        self.postbox = postbox
        self.reference = reference
        self.size = size
        self.location = location
        self.contentType = contentType
        self.fetchAutomatically = fetchAutomatically
        self.identity = "resource:\(reference.resource.id.stringRepresentation):\(size)"
        super.init()
        keep.set(postbox.mediaBox.keepResource(id: reference.resource.id).start())
    }

    deinit {
        keep.dispose()
        readAhead.dispose()
        for request in requests.values { request.subscription.dispose(); request.fetch.dispose(); request.reply(nil) }
    }

    public func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        guard offset >= 0, offset <= size, count > 0, count <= IsolatedMediaFileInput.maximumRead else { reply(nil); return }
        queue.async { [weak self] in
            guard let self, !self.cancelled, self.requests.count < 4 else { reply(nil); return }
            let count = min(Int64(count), self.size - offset)
            guard count > 0 else { reply(Data()); return }
            let range = offset ..< offset + count
            let id = UUID()
            let request = Read(range: range, reply: reply)
            self.requests[id] = request
            request.subscription.set((self.postbox.mediaBox.resourceData(self.reference.resource, size: self.size, in: range, mode: .complete, notifyAboutIncomplete: self.fetchAutomatically)
                |> deliverOn(self.queue)).start(next: { [weak self] data, complete in
                    guard let self, let request = self.requests[id] else { return }
                    if complete || data.count == count {
                        self.finish(id, data: data.count <= count ? data : nil)
                    } else if self.fetchAutomatically, self.activeReadAhead == nil, !request.ownsFetch {
                        self.readAheadRange = nil
                        self.updateReadAhead(request.range)
                    }
                }, completed: { [weak self] in
                    self?.finish(id, data: nil)
                }))
            if self.fetchAutomatically {
                self.updateReadAhead(range)
            }
        }
    }

    public func cancelPendingReads() {
        queue.async {
            for id in Array(self.requests.keys) { self.finish(id, data: nil) }
        }
    }

    public func cancel() {
        queue.async {
            guard !self.cancelled else { return }
            self.cancelled = true
            self.keep.dispose()
            self.readAhead.dispose()
            self.readAheadRange = nil
            self.activeReadAhead = nil
            for id in Array(self.requests.keys) { self.finish(id, data: nil) }
        }
    }

    private func updateReadAhead(_ requested: Range<Int64>) {
        if let current = readAheadRange, current.lowerBound <= requested.lowerBound,
           requested.upperBound <= current.upperBound,
           current.upperBound == size || current.upperBound - requested.upperBound >= Self.readAheadBytes / 2 {
            return
        }
        let end = requested.lowerBound + min(size - requested.lowerBound, Self.readAheadBytes)
        let range = requested.lowerBound ..< max(requested.upperBound, end)
        for (id, request) in requests where !request.ownsFetch && (request.range.lowerBound < range.lowerBound || request.range.upperBound > range.upperBound) {
            fetchRange(for: id, retryOnEnd: true)
        }
        let token = UUID()
        readAheadRange = range
        activeReadAhead = token
        readAhead.set(fetchRange(range) { [weak self] in
            guard let self, self.activeReadAhead == token else { return }
            self.activeReadAhead = nil
            for (id, request) in self.requests where !request.ownsFetch {
                self.checkCachedRange(for: id, retry: true)
            }
        })
    }

    private func fetchRange(_ range: Range<Int64>, ended: @escaping () -> Void) -> Disposable {
        (fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: location, userContentType: contentType, reference: reference, range: (range, .elevated), statsCategory: .generic)
            |> deliverOn(queue)).start(error: { _ in ended() }, completed: ended)
    }

    private func fetchRange(for id: UUID, retryOnEnd: Bool) {
        guard let request = requests[id] else { return }
        request.ownsFetch = true
        request.fetch.set(fetchRange(request.range) { [weak self] in
            self?.checkCachedRange(for: id, retry: retryOnEnd)
        })
    }

    private func checkCachedRange(for id: UUID, retry: Bool) {
        guard let request = requests[id] else { return }
        request.ownsFetch = true
        request.fetch.set((postbox.mediaBox.resourceData(reference.resource, size: size, in: request.range, mode: .partial)
            |> then(.single((Data(), false)))
            |> take(1)
            |> deliverOn(queue)).start(next: { [weak self] data, complete in
                guard let self, let request = self.requests[id] else { return }
                if complete || data.count == request.range.count {
                    self.finish(id, data: data.count <= request.range.count ? data : nil)
                } else if retry {
                    self.fetchRange(for: id, retryOnEnd: false)
                } else {
                    self.finish(id, data: nil)
                }
            }))
    }

    private func finish(_ id: UUID, data: Data?) {
        guard let request = requests.removeValue(forKey: id) else { return }
        request.subscription.dispose()
        request.fetch.dispose()
        request.reply(data)
    }
}

public func openIsolatedMedia(path: String, audio: Bool, hardware: Bool = true, ignoreEditList: Bool = false, prefetchVideo: Bool = false, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        guard let input = IsolatedMediaFileInput(path: path) else { completion(.failure(.rejected)); return }
        openIsolatedMedia(input: input, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, prefetchVideo: prefetchVideo, completion: completion)
    }
}

public func openCancellableIsolatedAudio(path: String, cancellation: MediaDecodeOpenCancellation, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        guard let input = IsolatedMediaFileInput(path: path, cancellation: cancellation) else {
            completion(.failure(cancellation.isCancelled ? .closed : .rejected))
            return
        }
        MediaDecodeClient.shared.openCancellableLocalInput(input, size: input.size, identity: input.identity,
                                                           audio: true, cancellation: cancellation, completion: completion)
    }
}

public func openIsolatedMedia(input: IsolatedMediaFileInput, audio: Bool, hardware: Bool = true, ignoreEditList: Bool = false, prefetchVideo: Bool = false, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    MediaDecodeClient.shared.open(input: input, size: input.size, identity: input.identity, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, prefetchVideo: prefetchVideo, completion: completion)
}

public func isolatedMediaPreparedImage(_ source: CIImage, rotation: Double, aspect: Double, maximumSize: CGSize, allowUpscaling: Bool = false) -> CIImage? {
    MediaDecodeImages.preparedImage(source, transform: CGAffineTransform(rotationAngle: rotation), aspect: aspect, maximumSize: maximumSize, allowUpscaling: allowUpscaling)
}

public func isolatedMediaImage(_ frame: MediaDecodeVideoFrame, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool = false) -> CGImage? {
    MediaDecodeImages.image(frame, info: info, maximumSize: maximumSize, allowUpscaling: allowUpscaling)
}

private func isolatedWebmThumbnail(path: String, maximumSize: CGSize) -> Signal<CGImage?, NoError> {
    guard maximumSize.width.isFinite, maximumSize.height.isFinite,
          maximumSize.width > 0, maximumSize.height > 0,
          maximumSize.width <= 2048, maximumSize.height <= 2048 else { return .single(nil) }
    return Signal { subscriber in
        let stream = Atomic<MediaDecodeStream?>(value: nil)
        let cancelled = Atomic(value: false)
        let queue = DispatchQueue.global(qos: .userInitiated)
        queue.async {
            guard !cancelled.with({ $0 }) else { return }
            guard let input = IsolatedMediaFileInput(path: path) else {
                if !cancelled.with({ $0 }) { subscriber.putNext(nil); subscriber.putCompletion() }
                return
            }
            var busy = MediaDecodeBackoff(initial: 0.01, maximum: 0.16)
            func deliver(_ image: CGImage?) {
                subscriber.putNext(image)
                subscriber.putCompletion()
            }
            func read(_ value: MediaDecodeStream) {
                value.read { result in
                    guard !cancelled.with({ $0 }) else { stream.swap(nil)?.close(); return }
                    if case .failure(.busy) = result {
                        queue.asyncAfter(deadline: .now() + busy.next()) { read(value) }
                        return
                    }
                    defer { stream.swap(nil)?.close() }
                    if case let .success(.video(frame)) = result {
                        deliver(isolatedMediaImage(frame, info: value.info, maximumSize: maximumSize))
                    } else {
                        deliver(nil)
                    }
                }
            }
            func attempt() {
                guard !cancelled.with({ $0 }) else { return }
                openIsolatedMedia(input: input, audio: false, prefetchVideo: true) { result in
                    guard !cancelled.with({ $0 }) else {
                        if case let .success(value) = result { value.close() }
                        return
                    }
                    if case .failure(.busy) = result {
                        queue.asyncAfter(deadline: .now() + busy.next()) { attempt() }
                        return
                    }
                    guard case let .success(value) = result else { deliver(nil); return }
                    busy.reset()
                    _ = stream.swap(value)
                    if cancelled.with({ $0 }) { stream.swap(nil)?.close(); return }
                    read(value)
                }
            }
            attempt()
        }
        return ActionDisposable {
            _ = cancelled.swap(true)
            stream.swap(nil)?.close()
        }
    }
}

public func isolatedMediaThumbnail(path: String, maximumSize: CGSize, webm: Bool = false, identity: String? = nil, sourceSize: ((CGSize) -> Void)? = nil) -> Signal<CGImage?, NoError> {
    guard maximumSize.width.isFinite, maximumSize.height.isFinite,
          maximumSize.width > 0, maximumSize.height > 0,
          maximumSize.width <= 2048, maximumSize.height <= 2048 else { return .single(nil) }
    if webm { return isolatedWebmThumbnail(path: path, maximumSize: maximumSize) }
    return Signal { subscriber in
        let cancelled = Atomic(value: false)
        let pending = Atomic<MediaDecodeRequest?>(value: nil)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let input = IsolatedMediaThumbnailInput(path: path, identity: identity, cancelled: { cancelled.with { $0 } }) else {
                if !cancelled.with({ $0 }) { subscriber.putNext(nil); subscriber.putCompletion() }
                return
            }
            var busy = MediaDecodeBackoff(initial: 0.01, maximum: 0.16)
            func request() {
                guard !cancelled.with({ $0 }) else { return }
                let request = MediaDecodeClient.shared.firstFrame(input: input, size: input.size, identity: input.identity, resourceIdentity: input.resourceIdentity, maximumSize: maximumSize) { result in
                    guard !cancelled.with({ $0 }) else { return }
                    if case .failure(.busy) = result {
                        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + busy.next()) { request() }
                        return
                    }
                    let buffer = try? result.get()
                    if let size = buffer.flatMap(MediaDecodeImages.thumbnailSourceSize) { sourceSize?(size) }
                    subscriber.putNext(buffer.flatMap { MediaDecodeImages.thumbnailImage($0) })
                    subscriber.putCompletion()
                }
                _ = pending.swap(request)
                if cancelled.with({ $0 }) { request.cancel() }
            }
            request()
        }
        return ActionDisposable {
            _ = cancelled.swap(true)
            pending.swap(nil)?.cancel()
        }
    }
}
