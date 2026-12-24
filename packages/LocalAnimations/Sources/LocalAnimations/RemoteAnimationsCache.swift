import Foundation
import ContentDigest
import PlatformServices

func remoteAnimationSha256(_ data: Data) -> String {
    SHA256Digest.hexadecimal(SHA256Digest.hash(data))
}

final class RemoteAnimationsCache {
    let directory: String

    init(directory: String) {
        self.directory = directory
    }

    func path(sha256: String) -> String {
        return (self.directory as NSString).appendingPathComponent("\(sha256).tgs")
    }

    static func verified(_ data: Data, size: Int64, sha256: String) -> Bool {
        return Int64(data.count) == size && remoteAnimationSha256(data) == sha256
    }

    func read(size: Int64, sha256: String) -> Data? {
        guard let file = Platform.current.regularFiles.readFile(URL(fileURLWithPath: path(sha256: sha256)), maximumBytes: Int(size)) else { return nil }
        let data = Data(file.bytes)
        return RemoteAnimationsCache.verified(data, size: size, sha256: sha256) ? data : nil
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
