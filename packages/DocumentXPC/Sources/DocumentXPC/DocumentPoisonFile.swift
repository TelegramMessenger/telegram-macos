import ContentDigest
import DocumentRecords
import Foundation
import PlatformServices

final class DocumentPoisonFile: DocumentFailurePolicy.Store {
    private final class Ledger {
        var keys: [Data]
        var generation: UInt64 = 1
        init(_ keys: [Data]) { self.keys = keys }
    }

    private static let keyBytes = SHA256Digest.byteCount
    private static let lock = NSLock()
    private static var ledgers: [String: Ledger] = [:]
    private let file: URL
    private let stamp: Data
    private let ledger: Ledger

    init(file: URL, build: String) {
        let stamp = Data(SHA256Digest.hash(Data("DocumentPoisonFile:\(build)".utf8)))
        self.file = file
        self.stamp = stamp
        ledger = Self.lock.withLock {
            let name = file.path + SHA256Digest.hexadecimal([UInt8](stamp))
            let ledger = Self.ledgers[name] ?? Ledger(Self.read(file, stamp: stamp))
            Self.ledgers[name] = ledger
            return ledger
        }
    }

    private static func read(_ file: URL, stamp: Data) -> [Data] {
        guard let bytes = Platform.current.regularFiles.readFile(file, maximumBytes: (DocumentFailurePolicy.maximumEntries + 1) * keyBytes)?.bytes,
              bytes.count % keyBytes == 0, bytes.starts(with: stamp) else { return [] }
        return stride(from: keyBytes, to: bytes.count, by: keyBytes).map { Data(bytes[$0 ..< $0 + keyBytes]) }
    }

    var currentGeneration: UInt64? { Self.lock.withLock { ledger.generation } }
    func recentKeys() -> (keys: [Data], generation: UInt64)? { Self.lock.withLock { (ledger.keys.reversed(), ledger.generation) } }
    func contains(_ key: Data) -> Bool? { Self.lock.withLock { ledger.keys.contains(key) } }
    func hasAnyPoison() -> Bool? { Self.lock.withLock { !ledger.keys.isEmpty } }

    func record(_ key: Data) -> Bool {
        guard key.count == Self.keyBytes else { return false }
        return Self.lock.withLock {
            guard !ledger.keys.contains(key) else { return true }
            let keys = ledger.keys.suffix(DocumentFailurePolicy.maximumEntries - 1) + [key]
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try keys.reduce(stamp, +).write(to: file, options: .atomic)
            } catch { return false }
            ledger.keys = Array(keys)
            ledger.generation += 1
            return true
        }
    }
}
