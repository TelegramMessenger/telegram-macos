import DocumentRecords
import Foundation
import PlatformServices

extension DocumentFailurePolicy {
    static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram", isDirectory: true)
            .appendingPathComponent("DocumentService", isDirectory: true)
            .appendingPathComponent("poison-v1.bin")
    }

    init(file: URL? = nil, build: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "") {
        self.init(store: file.map { DocumentPoisonFile(file: $0.appendingPathExtension("keys"), build: build) })
        guard let file else { return }
        let files = Platform.current.regularFiles
        for suffix in ["", "-journal", "-wal", "-shm"] { files.removeFile(file.path + ".sqlite3" + suffix) }
        guard let legacy = files.readFile(file, maximumBytes: Self.maximumLegacyBytes) else { return }
        if importLegacy(legacy.bytes) { files.removeFile(file.path) }
    }
}
