import ContentDigest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation
import MediaDecodeValidation

struct MediaDecodeFile {
    let handle: FileHandle
    let size: Int64
    let fingerprint: String
    let key: String

    init?(path: String) {
        let descriptor = openMediaFile(path)
        guard descriptor >= 0 else { return nil }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let fingerprint = MediaDecodeInput.fingerprint(file: descriptor, size: Int64(info.st_size)) else { return nil }
        size = Int64(info.st_size)
        self.fingerprint = fingerprint
        key = MediaDecodeInput.identity(info: info, fingerprint: fingerprint)
    }

    var digest: String? { MediaDecodeInput.contentKey(file: handle.fileDescriptor, size: size) }
}

private func openMediaFile(_ path: String) -> Int32 {
    #if canImport(Darwin)
    return Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    #else
    return Glibc.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    #endif
}

enum MediaDecodeInput {
    static func accepts(size: Int64) -> Bool { size > 0 && size <= MediaDecodeLimits.maximumInputBytes }

    static func digest(_ data: Data) -> String {
        SHA256Digest.hexadecimal(SHA256Digest.hash(data))
    }

    private static func fileTimes(_ info: stat) -> (modificationSeconds: Int64, modificationNanoseconds: Int64, changeSeconds: Int64, changeNanoseconds: Int64) {
        #if os(Linux)
        return (Int64(info.st_mtim.tv_sec), Int64(info.st_mtim.tv_nsec), Int64(info.st_ctim.tv_sec), Int64(info.st_ctim.tv_nsec))
        #else
        return (Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec), Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec))
        #endif
    }

    static func identity(info: stat, fingerprint: String) -> String {
        let times = fileTimes(info)
        return digest(Data("file:\(info.st_dev):\(info.st_ino):\(info.st_size):\(times.modificationSeconds):\(times.modificationNanoseconds):\(times.changeSeconds):\(times.changeNanoseconds):\(fingerprint)".utf8))
    }

    static func fingerprint(file: Int32, size: Int64) -> String? {
        guard accepts(size: size) else { return nil }
        var data = MediaDecodeWire.encode([size])
        let length = Int(min(size, 4096))
        let offsets: [Int64] = size > 4096 ? [0, size - Int64(length)] : [0]
        for offset in offsets {
            var bytes = [UInt8](repeating: 0, count: length)
            var count: Int
            repeat { count = pread(file, &bytes, length, off_t(offset)) } while count < 0 && errno == EINTR
            guard count == length else { return nil }
            data.append(contentsOf: bytes)
        }
        return digest(data)
    }

    static func contentKey(file: Int32, size: Int64) -> String? {
        var digest = SHA256Digest()
        var bytes = [UInt8](repeating: 0, count: 256 * 1024)
        var offset: Int64 = 0
        while offset < size {
            let length = min(bytes.count, Int(size - offset))
            let count = pread(file, &bytes, length, off_t(offset))
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            digest.update(count == bytes.count ? bytes : Array(bytes[..<count]))
            offset += Int64(count)
        }
        return SHA256Digest.hexadecimal(digest.finalize())
    }
}
