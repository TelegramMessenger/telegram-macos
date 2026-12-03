import Foundation
import Darwin
import CommonCrypto
import CoreVideo
import CoreImage
import MediaDecodeXPC
#if canImport(Postbox)
import Postbox
final class IsolatedMediaFileInput: NSObject, MediaDecodeInputXPC {
    static let maximumRead = 512 * 1024
    private let queue = DispatchQueue(label: "org.telegram.media.file-input", qos: .userInitiated)
    private let reader: MediaBoxFileReader
    let size: Int64
    let identity: String

    init?(path: String) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let reader = MediaBoxContent.reader(path: path), reader.contentSize > 0 else { return nil }
        self.reader = reader
        self.size = reader.contentSize
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        var bytes = [UInt8](repeating: 0, count: Self.maximumRead)
        var offset: Int64 = 0
        while offset < reader.contentSize {
            let count = Int(min(Int64(bytes.count), reader.contentSize - offset))
            let read = bytes.withUnsafeMutableBytes { reader.read($0.baseAddress!, count: count, at: offset) }
            guard read > 0, read <= count else { return nil }
            bytes.withUnsafeBytes { _ = CC_SHA256_Update(&context, $0.baseAddress, CC_LONG(read)) }
            offset += Int64(read)
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        let alphabet = Array("0123456789abcdef".utf8)
        self.identity = "content:" + String(decoding: digest.flatMap { [alphabet[Int($0 >> 4)], alphabet[Int($0 & 15)]] }, as: UTF8.self)
    }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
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

func mediaLabOpenIsolatedMedia(client: MediaDecodeClient, path: String, audio: Bool, hardware: Bool = true, ignoreEditList: Bool = false, prefetchVideo: Bool = false, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        guard let input = IsolatedMediaFileInput(path: path) else { completion(.failure(.rejected)); return }
        client.open(input: input, size: input.size, identity: input.identity, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, prefetchVideo: prefetchVideo, completion: completion)
    }
}

#else
func mediaLabOpenIsolatedMedia(client: MediaDecodeClient, path: String, audio: Bool, hardware: Bool = true, ignoreEditList: Bool = false, prefetchVideo: Bool = false, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    completion(.failure(.unavailable))
}
#endif
#if canImport(SwiftSignalKit)
import SwiftSignalKit
#endif
func mediaLabRequestThumbnail(client: MediaDecodeClient, path: String, identity: String? = nil, sourceSize: ((CGSize) -> Void)? = nil, completion: @escaping (CGImage?) -> Void) -> () -> Void {
    #if canImport(Postbox) && canImport(SwiftSignalKit)
    let maximumSize = CGSize(width: 800, height: 800)
        let cancelled = Atomic(value: false)
        let pending = Atomic<MediaDecodeRequest?>(value: nil)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let input = IsolatedMediaThumbnailInput(path: path, identity: identity, cancelled: { cancelled.with { $0 } }) else {
                if !cancelled.with({ $0 }) { completion(nil) }
                return
            }
            func request() {
                guard !cancelled.with({ $0 }) else { return }
                let request = client.firstFrame(input: input, size: input.size, identity: input.identity, resourceIdentity: input.resourceIdentity, maximumSize: maximumSize) { result in
                    guard !cancelled.with({ $0 }) else { return }
                    if case .failure(.busy) = result {
                        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.01) { request() }
                        return
                    }
                    let buffer = try? result.get()
                    if let size = buffer.flatMap(MediaDecodeImages.thumbnailSourceSize) { sourceSize?(size) }
                    completion(buffer.flatMap { MediaDecodeImages.thumbnailImage($0) })
                }
                _ = pending.swap(request)
                if cancelled.with({ $0 }) { request.cancel() }
            }
            request()
        }
        return {
            _ = cancelled.swap(true)
            pending.swap(nil)?.cancel()
        }
    #else
    completion(nil)
    return {}
    #endif
}
