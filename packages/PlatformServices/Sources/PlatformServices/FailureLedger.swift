import Foundation

public final class FailureLedger {
    public static let keyBytes = 32
    private let lock = NSLock()
    private let files = Platform.current.regularFiles
    private let file: URL?
    private let build: String
    private let maximumCount: Int
    private var keys: [Data] = []
    private var known = Set<Data>()
    private var unsaved: [[Data]] = []
    private var version: String?
    private var loaded = false

    public init(at file: URL?, build: String = PlatformRegularFiles.appBuild, maximumCount: Int = 32_767, replacing old: [String] = []) {
        (self.file, self.build, self.maximumCount) = (file, build, maximumCount)
        for name in old { file.map { files.removeFile($0.deletingLastPathComponent().appendingPathComponent(name).path) } }
        _ = lock.withLock { load() }
    }

    public var isEmpty: Bool { lock.withLock { known.isEmpty && load() && known.isEmpty } }
    var savedKeys: [Data]? { lock.withLock { load() ? keys : nil } }

    public func contains(_ key: Data) -> Bool {
        lock.withLock {
            if unsaved.contains(where: { $0.contains(key) }) { save() }
            return known.contains(key) || load() && known.contains(key)
        }
    }

    @discardableResult
    public func record(_ key: Data) -> Bool { record([key]) }

    @discardableResult
    public func record(_ keys: [Data], together: Bool = false) -> Bool {
        lock.withLock {
            guard keys.allSatisfy({ $0.count == Self.keyBytes }) else { return false }
            let added = keys.filter { known.insert($0).inserted }
            if !added.isEmpty { unsaved += together ? [keys] : added.map { [$0] } }
            return save()
        }
    }

    private var stamp: Data { Data("\(build) failures".utf8.prefix(Self.keyBytes)) + Data(count: max(0, Self.keyBytes - build.utf8.count - 9)) }
    private var revision: String? { file.flatMap { files.version(ofFile: $0.path) }.map { "\($0.size):\($0.stamp)" } }

    private func replace(_ entries: [Data]) -> Bool {
        guard let file else { return false }
        let data = entries.suffix(maximumCount).reduce(into: stamp) { $0.append($1) }
        return (try? files.withStagedFile(for: file) { staged in
            try data.write(to: staged, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
            return files.moveFile(staged.path, replacing: file.path)
        }) == true
    }

    private func refresh(_ file: URL) -> Bool {
        if loaded, version == revision { return true }
        let info = files.version(ofFile: file.path), maximumBytes = (maximumCount + 1) * Self.keyBytes
        if files.isLink(file.path) || info?.size == 0 || (info?.size ?? 0) > maximumBytes {
            guard replace(keys) else { return false }
        } else if info != nil {
            guard let bytes = files.readFile(file, maximumBytes: maximumBytes)?.bytes else { return false }
            let isCut = bytes.count % Self.keyBytes != 0
            if !loaded && (build.isEmpty || bytes.starts(with: stamp)) || loaded && !isCut {
                keys = stride(from: Self.keyBytes, to: bytes.count - bytes.count % Self.keyBytes, by: Self.keyBytes).map { Data(bytes[$0 ..< $0 + Self.keyBytes]) }
                known.formUnion(keys)
                guard !isCut || replace(keys) else { return false }
            } else if !replace(keys) { return false }
        } else if !keys.isEmpty, !replace(keys) { return false }
        version = revision
        loaded = true
        return true
    }

    private func load() -> Bool {
        guard let file, !loaded || version != revision else { return true }
        if !loaded, revision == nil, !files.isLink(file.path) {
            loaded = true
            return true
        }
        return files.withLockedDirectory(file.deletingLastPathComponent().path) { refresh(file) } == true
    }

    @discardableResult
    private func save() -> Bool {
        guard !unsaved.isEmpty else { return true }
        let directory = file?.deletingLastPathComponent().path
        if let directory { try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        guard let file, let directory else {
            keep(unsaved.flatMap { $0 })
            return true
        }
        return files.withLockedDirectory(directory) {
            guard refresh(file) else { return false }
            let saved = Set(keys), added = unsaved.filter { !$0.allSatisfy(saved.contains) }.flatMap { $0 }
            if version == nil || keys.count + added.count > maximumCount {
                guard replace(keys + added) else { return false }
            } else {
                guard added.isEmpty || files.append(added.flatMap { $0 }, to: file.path, synchronize: true) == added.count * Self.keyBytes else { return false }
            }
            keep(added)
            version = revision
            return true
        } ?? false
    }

    private func keep(_ added: [Data]) {
        keys += added
        unsaved = []
        guard keys.count > maximumCount else { return }
        keys.removeFirst(keys.count - maximumCount)
        known = Set(keys)
    }
}
