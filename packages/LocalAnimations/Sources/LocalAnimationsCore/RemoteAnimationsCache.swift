import Foundation
import ContentDigest
import PlatformServices

public func remoteResourceKey(name: String, ext: String) -> String {
    return ext.isEmpty ? name : "\(name).\(ext)"
}

public func remoteAnimationSha256(_ data: Data) -> String {
    SHA256Digest.hexadecimal(SHA256Digest.hash(data))
}

public final class RemoteAnimationsCache {
    let directory: String

    public init(directory: String) {
        self.directory = directory
    }

    func path(sha256: String) -> String {
        return (self.directory as NSString).appendingPathComponent("\(sha256).tgs")
    }

    public static func verified(_ data: Data, size: Int64, sha256: String) -> Bool {
        return Int64(data.count) == size && remoteAnimationSha256(data) == sha256
    }

    public func read(size: Int64, sha256: String) -> Data? {
        guard let file = Platform.current.regularFiles.readFile(URL(fileURLWithPath: path(sha256: sha256)), maximumBytes: Int(size)) else { return nil }
        let data = Data(file.bytes)
        return RemoteAnimationsCache.verified(data, size: size, sha256: sha256) ? data : nil
    }

    func prepareDirectory() -> Bool {
        let files = Platform.current.regularFiles
        try? FileManager.default.createDirectory(atPath: self.directory.pathWithSingleSlashes.deletingLastPathComponent, withIntermediateDirectories: true)
        guard files.createPrivateDirectory(self.directory) || files.isOwnedDirectory(self.directory) else { return false }
        chmod(self.directory, 0o700)
        return true
    }

    public func write(_ data: Data, sha256: String) -> Bool {
        guard self.prepareDirectory() else { return false }
        let temporary = (self.directory as NSString).appendingPathComponent(".\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: temporary, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        let files = Platform.current.regularFiles
        if !files.moveFile(temporary, replacing: self.path(sha256: sha256)) {
            files.removeFile(temporary)
            return false
        }
        return true
    }
}
