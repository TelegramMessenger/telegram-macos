import ContentDigest
import DocumentRecords
import Foundation
import PlatformServices

final class DocumentPoisonFile: DocumentFailurePolicy.Store {
    private static let keyBytes = SHA256Digest.byteCount
    private static let maximumBytes = 1 << 20
    private let lock = NSLock()
    private let files = Platform.current.regularFiles
    private let file: URL
    private let build: String
    private let stamp: [UInt8]
    private var keys: [Data] = []
    private var known = Set<Data>()
    private var generation: UInt64 = 1
    private var version: String?
    private var loaded = false

    init(file: URL, build: String) {
        self.file = file
        self.build = build
        stamp = SHA256Digest.hash(Data("DocumentPoisonFile:\(build)".utf8))
    }

    private var directory: String { file.deletingLastPathComponent().path }
    private var revision: String? { files.version(ofFile: file.path).map { "\($0.size):\($0.stamp)" } }

    private func replace(_ entries: [Data]) -> Bool {
        let data = entries.suffix(Self.maximumBytes / Self.keyBytes - 1).reduce(into: Data(stamp)) { $0.append($1) }
        return (try? files.withStagedFile(for: file) { staged in
            try data.write(to: staged, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
            return files.moveFile(staged.path, replacing: file.path)
        }) == true
    }

    private func refresh() -> Bool {
        if loaded, version == revision { return true }
        let info = files.version(ofFile: file.path)
        if files.isLink(file.path) || info?.size == 0 || (info?.size ?? 0) > Self.maximumBytes {
            guard replace(keys) else { return false }
        } else if info != nil {
            guard let bytes = files.readFile(file, maximumBytes: Self.maximumBytes)?.bytes else { return false }
            if bytes.count % Self.keyBytes != 0 || (!loaded && !build.isEmpty && !bytes.starts(with: stamp)) {
                guard replace(keys) else { return false }
            } else {
                keys = stride(from: Self.keyBytes, to: bytes.count, by: Self.keyBytes).map { Data(bytes[$0 ..< $0 + Self.keyBytes]) }
                known = Set(keys)
            }
        } else if !keys.isEmpty, !replace(keys) { return false }
        version = revision
        loaded = true
        generation &+= 1
        return true
    }

    private func read<T>(_ body: () -> T) -> T? {
        lock.withLock {
            if loaded, version == revision { return body() }
            if !loaded, revision == nil, !files.isLink(file.path) {
                loaded = true
                return body()
            }
            guard files.withLockedDirectory(directory, { refresh() }) == true else { return nil }
            return body()
        }
    }

    var currentGeneration: UInt64? { read { generation } }
    func recentKeys() -> (keys: [Data], generation: UInt64)? { read { (keys.reversed(), generation) } }
    func hasAnyPoison() -> Bool? { read { !keys.isEmpty } }
    func contains(_ key: Data) -> Bool? { read { known.contains(key) } }

    func record(_ key: Data) -> Bool {
        guard key.count == Self.keyBytes else { return false }
        return lock.withLock {
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            return files.withLockedDirectory(directory) {
                guard refresh() else { return false }
                if known.contains(key) { return true }
                if version == nil || keys.count >= Self.maximumBytes / Self.keyBytes - 1 {
                    guard replace(keys + [key]) else { return false }
                    if keys.count >= Self.maximumBytes / Self.keyBytes - 1 { known.remove(keys.removeFirst()) }
                } else {
                    guard files.append(Array(key), to: file.path, synchronize: true) == Self.keyBytes else { return false }
                }
                keys.append(key)
                known.insert(key)
                generation &+= 1
                version = revision
                return true
            } ?? false
        }
    }
}
