import Foundation
import PlatformServices

extension FailureLedger {
    static var documentFile: URL? {
        PlatformRegularFiles.failureLedger("DocumentService/poison-v1.bin")
    }

    convenience init(file: URL?, build: String = PlatformRegularFiles.appBuild) {
        self.init(at: file?.appendingPathExtension("keys"), build: build, replacing: ["", "-journal", "-wal", "-shm"].compactMap { suffix in file.map { $0.lastPathComponent + ".sqlite3" + suffix } })
        let files = Platform.current.regularFiles
        guard let file, let old = files.readFile(file, maximumBytes: 1 + 4096 * Self.keyBytes)?.bytes, old.count % Self.keyBytes == 1, old[0] <= 1 else { return }
        if record(stride(from: 1, to: old.count, by: Self.keyBytes).map { Data(old[$0 ..< $0 + Self.keyBytes]) }) { files.removeFile(file.path) }
    }
}
