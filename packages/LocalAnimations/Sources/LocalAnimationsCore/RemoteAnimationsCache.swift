import Foundation
import ContentDigest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

public func remoteAnimationSha256(_ data: Data) -> String {
    SHA256Digest.hexadecimal(SHA256Digest.hash(data))
}

public final class RemoteAnimationsCache {
    public let directory: String

    public init(directory: String) {
        self.directory = directory
    }

    public func path(sha256: String) -> String {
        return (self.directory as NSString).appendingPathComponent("\(sha256).tgs")
    }

    public static func readRegularFile(_ path: String, maximumSize: Int64) -> Data? {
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
            #if canImport(Darwin)
            let count = Darwin.read(descriptor, &chunk, wanted)
            #elseif canImport(Glibc)
            let count = SwiftGlibc.read(descriptor, &chunk, wanted)
            #elseif canImport(Musl)
            let count = Musl.read(descriptor, &chunk, wanted)
            #endif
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

    public static func verified(_ data: Data, size: Int64, sha256: String) -> Bool {
        return Int64(data.count) == size && remoteAnimationSha256(data) == sha256
    }

    public func read(size: Int64, sha256: String) -> Data? {
        guard let data = RemoteAnimationsCache.readRegularFile(self.path(sha256: sha256), maximumSize: size), RemoteAnimationsCache.verified(data, size: size, sha256: sha256) else {
            return nil
        }
        return data
    }

    public func prepareDirectory() -> Bool {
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

    public func write(_ data: Data, sha256: String) -> Bool {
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
