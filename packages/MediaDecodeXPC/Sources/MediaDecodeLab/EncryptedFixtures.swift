import Foundation
#if canImport(Postbox)
import Postbox
#endif

let mediaLabEncryptedInputPath = "production-encrypted-MediaBox"

final class MediaLabEncryptedFixtures {
    let directory: URL
    #if canImport(Postbox)
    private let encryption: MediaLabEncryption
    #endif

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Postbox)
        encryption = MediaLabEncryption(directory: directory.path)
        #else
        throw MediaLabFailure.message("Pinned beta MediaBox module is missing")
        #endif
    }

    func write(_ data: Data, name: String) throws -> URL {
        let path = directory.appendingPathComponent(name)
        #if canImport(Postbox)
        guard MediaBoxContent.write(data, to: path.path),
              MediaBoxContent.isProtected(path: path.path), MediaBoxContent.isEncrypted(path: path.path),
              MediaBoxContent.read(path: path.path) == data,
              try Data(contentsOf: path) != data else {
            throw MediaLabFailure.message("Encrypted fixture failed verification")
        }
        return path
        #else
        throw MediaLabFailure.message("Pinned beta MediaBox module is missing")
        #endif
    }
}
