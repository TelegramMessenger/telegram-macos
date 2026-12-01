import Foundation
public struct MediaResourceData {
    public let storagePath: String
    public let complete: Bool
    public let offset: Int64
    public let size: Int64
}
enum MediaBoxPurgeJournal {
    static func startTime(of pid: Int32) -> Int64? { nil }
}
func postboxLog(_ value: String) { fputs(value, stderr) }
func fileSize(_ path: String) -> Int64? {
    var info = stat()
    return stat(path, &info) == 0 ? info.st_size : nil
}

public final class MediaLabEncryption {
    private let encryption = MediaBoxEncryption()

    public init(directory: String) {
        let key = MediaBoxEncryptionKey(id: 1, key: Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) }))!
        encryption.keyProvider = { key }
        encryption.encryptsWrites = true
        MediaBoxEncryptionRegistry.register(basePath: directory, encryption: encryption)
    }
}
