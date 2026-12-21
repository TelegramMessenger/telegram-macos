import Foundation
import CommonCrypto

func remoteAnimationSha256(_ data: Data) -> String {
    var context = CC_SHA256_CTX()
    CC_SHA256_Init(&context)
    var chunk = [UInt8](repeating: 0, count: min(data.count, 1 << 16))
    var offset = 0
    while offset < data.count {
        let length = min(chunk.count, data.count - offset)
        data.copyBytes(to: &chunk, from: data.startIndex + offset ..< data.startIndex + offset + length)
        CC_SHA256_Update(&context, chunk, CC_LONG(length))
        offset += length
    }
    var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    CC_SHA256_Final(&digest, &context)
    return digest.map { String(format: "%02x", $0) }.joined()
}

final class RemoteAnimationsCache {
    let directory: String

    init(directory: String) {
        self.directory = directory
    }

    func path(sha256: String) -> String {
        return (self.directory as NSString).appendingPathComponent("\(sha256).tgs")
    }

    static func readRegularFile(_ path: String, maximumSize: Int64) -> Data? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            return nil
        }
        defer {
            close(descriptor)
        }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size >= 0, Int64(info.st_size) <= maximumSize else {
            return nil
        }
        let capacity = Int(maximumSize) + 1
        var buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: min(capacity, 1 << 16))
        while buffer.count < capacity {
            let wanted = min(chunk.count, capacity - buffer.count)
            let count = Darwin.read(descriptor, &chunk, wanted)
            if count < 0 || count > wanted {
                return nil
            }
            if count == 0 {
                break
            }
            buffer.append(contentsOf: chunk[0 ..< count])
        }
        guard Int64(buffer.count) <= maximumSize else {
            return nil
        }
        return Data(buffer)
    }

    static func verified(_ data: Data, size: Int64, sha256: String) -> Bool {
        return Int64(data.count) == size && remoteAnimationSha256(data) == sha256
    }

    func read(size: Int64, sha256: String) -> Data? {
        guard let data = RemoteAnimationsCache.readRegularFile(self.path(sha256: sha256), maximumSize: size), RemoteAnimationsCache.verified(data, size: size, sha256: sha256) else {
            return nil
        }
        return data
    }

    func prepareDirectory() -> Bool {
        let parent = (self.directory as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        var info = stat()
        if lstat(self.directory, &info) != 0 {
            guard mkdir(self.directory, 0o700) == 0 || errno == EEXIST else {
                return false
            }
            guard lstat(self.directory, &info) == 0 else {
                return false
            }
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == getuid() else {
            return false
        }
        if (info.st_mode & 0o077) != 0 {
            chmod(self.directory, 0o700)
        }
        return true
    }

    func write(_ data: Data, sha256: String) -> Bool {
        guard self.prepareDirectory() else {
            return false
        }
        let temporary = (self.directory as NSString).appendingPathComponent(".\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: temporary, contents: data, attributes: [.posixPermissions: 0o600]) else {
            return false
        }
        if rename(temporary, self.path(sha256: sha256)) != 0 {
            unlink(temporary)
            return false
        }
        return true
    }
}
