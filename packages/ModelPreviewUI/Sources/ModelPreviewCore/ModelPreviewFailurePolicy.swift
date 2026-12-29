import ContentDigest
import Foundation
import ModelPreviewPolicy
import PlatformServices

struct ModelPreviewFailurePolicy {
    private let ledger: FailureLedger
    private var failures: [TimeInterval] = []

    static var defaultFile: URL? {
        PlatformRegularFiles.failureLedger("ModelPreview/failures.bin")
    }

    init(file: URL? = Self.defaultFile, build: String = PlatformRegularFiles.appBuild) {
        ledger = FailureLedger(at: file, build: build, maximumCount: 512, replacing: ["quarantine-v1.json", "quarantine-v1.json.build"])
    }

    private static func key(_ size: Int64, _ format: String, _ digest: Data = Data()) -> Data {
        Data(SHA256Digest.hash(Data("\(size):\(format):".utf8) + digest))
    }

    func contains(_ file: FileHandle, format: String) -> Bool {
        guard let size = Platform.current.regularFiles.readOnlySize(file, maximumBytes: ModelPreviewLimits.standard.maxFileSize) else { return false }
        return contains(size: size, format: format) { Self.digest(file, size: size) }
    }

    func contains(size: Int64, format: String, digest: () -> Data?) -> Bool {
        guard ledger.contains(Self.key(size, format)), let digest = digest() else { return false }
        return ledger.contains(Self.key(size, format, digest))
    }

    func record(_ file: FileHandle, format: String) {
        guard let size = Platform.current.regularFiles.readOnlySize(file, maximumBytes: ModelPreviewLimits.standard.maxFileSize),
              let digest = Self.digest(file, size: size) else { return }
        record(size: size, format: format, digest: digest)
    }

    func record(size: Int64, format: String, digest: Data) {
        ledger.record([Self.key(size, format, digest), Self.key(size, format)], together: true)
    }

    mutating func recordFailure(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        failures = Array((failures.filter { now - $0 < 60 } + [now]).suffix(8))
    }

    func allowsConnection(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        failures.filter { now - $0 < 60 }.count < 8
    }

    static func digest(_ file: FileHandle, size: Int64) -> Data? {
        var hash = SHA256Digest()
        guard Platform.current.regularFiles.readChunks(file, size: size, consume: { hash.update($0) }) else { return nil }
        return Data(hash.finalize())
    }
}

public enum ModelPreviewFileDescriptor {
    public static func acceptable(_ file: FileHandle, maximumSize: Int64) -> Bool {
        Platform.current.regularFiles.readOnlySize(file, maximumBytes: maximumSize) != nil
    }
}
