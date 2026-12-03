import Foundation
import CommonCrypto

public final class LocalAgentPayload: Equatable {
    public let count: Int
    private let reader: (UnsafeMutableRawPointer, Int, Int64) -> Int

    public init(data: Data) {
        self.count = data.count
        self.reader = { buffer, length, offset in
            let start = Int(offset)
            let end = min(data.count, start + length)
            guard start >= 0, start < end else {
                return 0
            }
            data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), from: data.startIndex + start ..< data.startIndex + end)
            return end - start
        }
    }

    public init(count: Int, read: @escaping (_ buffer: UnsafeMutableRawPointer, _ count: Int, _ offset: Int64) -> Int) {
        self.count = count
        self.reader = read
    }

    public static func == (lhs: LocalAgentPayload, rhs: LocalAgentPayload) -> Bool {
        return lhs === rhs
    }

    func chunks(size: Int, _ body: (UnsafeRawBufferPointer) -> Bool) -> Bool {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(size, 1), alignment: 16)
        defer { buffer.deallocate() }
        var offset = 0
        while offset < count {
            let wanted = min(size, count - offset)
            var filled = 0
            while filled < wanted {
                let read = reader(buffer.advanced(by: filled), wanted - filled, Int64(offset + filled))
                if read <= 0 {
                    return false
                }
                filled += read
            }
            guard body(UnsafeRawBufferPointer(start: buffer, count: filled)) else {
                return false
            }
            offset += filled
        }
        return true
    }

    public func data() -> Data? {
        var result = Data(capacity: count)
        guard chunks(size: LocalAgentFileTransfer.chunkSize, { result.append($0.bindMemory(to: UInt8.self)); return true }) else {
            return nil
        }
        return result
    }

    func appendBase64(to output: inout Data) -> Bool {
        return chunks(size: LocalAgentFileTransfer.chunkSize / 3 * 3) { chunk in
            autoreleasepool {
                output.append(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: chunk.baseAddress!), count: chunk.count, deallocator: .none).base64EncodedData())
            }
            return true
        }
    }

    public func base64() -> String? {
        var encoded = Data(capacity: (count + 2) / 3 * 4)
        guard appendBase64(to: &encoded) else {
            return nil
        }
        return String(decoding: encoded, as: UTF8.self)
    }
}

public struct LocalAgentTransferRef: Equatable {
    public static let maximumBytes = 40 * 1024 * 1024
    static let keys: Set<String> = ["file", "bytes", "sha256", "key", "iv"]

    public let name: String
    public let bytes: Int
    public let sha256: String
    public let key: Data
    public let iv: Data

    public init(name: String, bytes: Int, sha256: String, key: Data, iv: Data) {
        self.name = name
        self.bytes = bytes
        self.sha256 = sha256
        self.key = key
        self.iv = iv
    }

    public init?(_ value: Any?) {
        guard let object = value as? [String: Any], Set(object.keys) == LocalAgentTransferRef.keys else {
            return nil
        }
        guard let name = object["file"] as? String, let number = object["bytes"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let sha256 = object["sha256"] as? String, let key = (object["key"] as? String).flatMap({ Data(base64Encoded: $0) }), let iv = (object["iv"] as? String).flatMap({ Data(base64Encoded: $0) }) else {
            return nil
        }
        let bytes = number.int64Value
        guard LocalAgentTransferRef.isValidName(name), bytes >= 0, bytes <= Int64(LocalAgentTransferRef.maximumBytes), Double(bytes) == number.doubleValue, LocalAgentTransferRef.isValidDigest(sha256), key.count == kCCKeySizeAES256, iv.count == kCCBlockSizeAES128 else {
            return nil
        }
        self.init(name: name, bytes: Int(bytes), sha256: sha256, key: key, iv: iv)
    }

    public var json: [String: Any] {
        return ["file": name, "bytes": bytes, "sha256": sha256, "key": key.base64EncodedString(), "iv": iv.base64EncodedString()]
    }

    public static func isValidName(_ name: String) -> Bool {
        return name.utf8.count == 32 && name.utf8.allSatisfy { (48 ... 57).contains($0) || (97 ... 102).contains($0) }
    }

    static func isValidDigest(_ digest: String) -> Bool {
        return digest.utf8.count == 64 && digest.utf8.allSatisfy { (48 ... 57).contains($0) || (97 ... 102).contains($0) }
    }

    static func looksLikeRef(_ value: Any?) -> Bool {
        guard let object = value as? [String: Any] else {
            return false
        }
        return object["file"] != nil && object["sha256"] != nil
    }
}

public enum LocalAgentTransferError: Error, Equatable {
    case unavailable
    case missing
    case malformed
    case notPlainFile
    case tooLarge
    case sizeMismatch
    case hashMismatch
    case io

    public var text: String {
        switch self {
        case .unavailable:
            return "the shared transfer folder isn't available"
        case .missing:
            return "the transferred file is missing"
        case .malformed:
            return "the transferred file reference is malformed"
        case .notPlainFile:
            return "the transferred file is not a plain file"
        case .tooLarge:
            return "the transferred file is too large"
        case .sizeMismatch:
            return "the transferred file has the wrong size"
        case .hashMismatch:
            return "the transferred file didn't arrive intact"
        case .io:
            return "the transferred file couldn't be read or written"
        }
    }
}

struct LocalAgentSHA256 {
    private var context = CC_SHA256_CTX()

    init() {
        CC_SHA256_Init(&context)
    }

    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        guard let base = bytes.baseAddress, bytes.count > 0 else {
            return
        }
        CC_SHA256_Update(&context, base, CC_LONG(bytes.count))
    }

    mutating func hex() -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

final class LocalAgentTransferCipher {
    private var cryptor: CCCryptorRef?

    init?(key: Data, iv: Data) {
        guard key.count == kCCKeySizeAES256, iv.count == kCCBlockSizeAES128 else {
            return nil
        }
        var created: CCCryptorRef?
        let status = key.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), ivBytes.baseAddress, keyBytes.baseAddress, kCCKeySizeAES256, nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &created)
            }
        }
        guard status == CCCryptorStatus(kCCSuccess), let created else {
            return nil
        }
        self.cryptor = created
    }

    deinit {
        if let cryptor {
            CCCryptorRelease(cryptor)
        }
    }

    func apply(_ input: UnsafeRawBufferPointer, into output: UnsafeMutableRawPointer) -> Bool {
        guard input.count > 0 else {
            return true
        }
        var moved = 0
        let status = CCCryptorUpdate(cryptor, input.baseAddress, input.count, output, input.count, &moved)
        return status == CCCryptorStatus(kCCSuccess) && moved == input.count
    }

    static func randomBytes(_ count: Int) -> Data? {
        var bytes = Data(count: count)
        bytes.withUnsafeMutableBytes { raw in
            arc4random_buf(raw.baseAddress!, raw.count)
        }
        return bytes.contains(where: { $0 != 0 }) ? bytes : nil
    }
}

private let excludedFoldersLock = NSLock()
private var excludedFolders: Set<String> = []

public struct LocalAgentTransferFolder: Equatable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    func openDirectory(create: Bool) -> Int32? {
        let path = url.path
        if create, mkdir(path, 0o700) != 0, errno != EEXIST {
            return nil
        }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            return nil
        }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == getuid() else {
            close(fd)
            return nil
        }
        if info.st_mode & 0o077 != 0 {
            fchmod(fd, 0o700)
        }
        if create {
            excludeFromBackup()
        }
        return fd
    }

    func excludeFromBackup() {
        excludedFoldersLock.lock()
        let fresh = excludedFolders.insert(url.path).inserted
        excludedFoldersLock.unlock()
        guard fresh else {
            return
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try? target.setResourceValues(values)
    }

    static func randomName() -> String? {
        return LocalAgentTransferCipher.randomBytes(16).map { $0.map { String(format: "%02x", $0) }.joined() }
    }

    public func write(_ payload: LocalAgentPayload) -> LocalAgentTransferRef? {
        guard payload.count <= LocalAgentTransferRef.maximumBytes, let key = LocalAgentTransferCipher.randomBytes(kCCKeySizeAES256), let iv = LocalAgentTransferCipher.randomBytes(kCCBlockSizeAES128), let cipher = LocalAgentTransferCipher(key: key, iv: iv) else {
            return nil
        }
        guard let directory = openDirectory(create: true) else {
            return nil
        }
        defer { close(directory) }
        guard let name = LocalAgentTransferFolder.randomName() else {
            return nil
        }
        let fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            return nil
        }
        fchmod(fd, 0o600)
        var hasher = LocalAgentSHA256()
        let sealed = UnsafeMutableRawPointer.allocate(byteCount: LocalAgentFileTransfer.chunkSize, alignment: 16)
        defer { sealed.deallocate() }
        let written = payload.chunks(size: LocalAgentFileTransfer.chunkSize) { chunk in
            hasher.update(chunk)
            guard cipher.apply(chunk, into: sealed) else {
                return false
            }
            var offset = 0
            while offset < chunk.count {
                let count = Darwin.write(fd, sealed.advanced(by: offset), chunk.count - offset)
                if count < 0 && errno == EINTR {
                    continue
                }
                if count <= 0 {
                    return false
                }
                offset += count
            }
            return true
        }
        let closed = close(fd) == 0
        guard written, closed else {
            unlinkat(directory, name, 0)
            return nil
        }
        return LocalAgentTransferRef(name: name, bytes: payload.count, sha256: hasher.hex(), key: key, iv: iv)
    }

    public func read(_ ref: LocalAgentTransferRef, limit: Int, consume: Bool = true, into sink: (UnsafeRawBufferPointer) -> Bool) -> LocalAgentTransferError? {
        guard LocalAgentTransferRef.isValidName(ref.name), let cipher = LocalAgentTransferCipher(key: ref.key, iv: ref.iv) else {
            return .malformed
        }
        guard ref.bytes <= min(limit, LocalAgentTransferRef.maximumBytes) else {
            if consume {
                remove(ref.name)
            }
            return .tooLarge
        }
        guard let directory = openDirectory(create: false) else {
            return .unavailable
        }
        defer { close(directory) }
        let fd = openat(directory, ref.name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            let problem: LocalAgentTransferError = errno == ELOOP ? .notPlainFile : .missing
            if consume {
                unlinkat(directory, ref.name, 0)
            }
            return problem
        }
        defer { close(fd) }
        var info = stat()
        let checked = fstat(fd, &info) == 0
        if consume {
            unlinkat(directory, ref.name, 0)
        }
        guard checked, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1, info.st_uid == getuid() else {
            return .notPlainFile
        }
        guard Int64(info.st_size) == Int64(ref.bytes) else {
            return .sizeMismatch
        }
        var hasher = LocalAgentSHA256()
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: LocalAgentFileTransfer.chunkSize, alignment: 16)
        let plain = UnsafeMutableRawPointer.allocate(byteCount: LocalAgentFileTransfer.chunkSize, alignment: 16)
        defer {
            buffer.deallocate()
            plain.deallocate()
        }
        var total = 0
        while true {
            let count = Darwin.read(fd, buffer, LocalAgentFileTransfer.chunkSize)
            if count < 0 && errno == EINTR {
                continue
            }
            if count < 0 {
                return .io
            }
            if count == 0 {
                break
            }
            total += count
            if total > ref.bytes {
                return .sizeMismatch
            }
            guard cipher.apply(UnsafeRawBufferPointer(start: buffer, count: count), into: plain) else {
                return .io
            }
            let chunk = UnsafeRawBufferPointer(start: plain, count: count)
            hasher.update(chunk)
            guard sink(chunk) else {
                return .io
            }
        }
        guard total == ref.bytes else {
            return .sizeMismatch
        }
        guard hasher.hex() == ref.sha256 else {
            return .hashMismatch
        }
        return nil
    }

    public func data(_ ref: LocalAgentTransferRef, limit: Int) -> Result<Data, LocalAgentTransferError> {
        var result = Data(capacity: min(ref.bytes, limit, LocalAgentTransferRef.maximumBytes))
        if let problem = read(ref, limit: limit, into: { result.append($0.bindMemory(to: UInt8.self)); return true }) {
            return .failure(problem)
        }
        return .success(result)
    }

    public func remove(_ name: String) {
        guard LocalAgentTransferRef.isValidName(name), let directory = openDirectory(create: false) else {
            return
        }
        unlinkat(directory, name, 0)
        close(directory)
    }

    @discardableResult
    public func sweep(olderThan age: TimeInterval = LocalAgentFileTransfer.maxAge, now: Date = Date()) -> Int {
        guard let directory = openDirectory(create: false) else {
            return 0
        }
        defer { close(directory) }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
            return 0
        }
        var removed = 0
        for name in names {
            var info = stat()
            guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0, (info.st_mode & S_IFMT) != S_IFDIR else {
                continue
            }
            let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
            let elapsed = now.timeIntervalSince(modified)
            if elapsed > age || elapsed < -LocalAgentFileTransfer.clockSkew || !LocalAgentTransferRef.isValidName(name) {
                if unlinkat(directory, name, 0) == 0 {
                    removed += 1
                }
            }
        }
        return removed
    }
}

public struct LocalAgentPeerIdentity: Hashable {
    public let pid: Int32
    public let version: UInt32

    public init(pid: Int32, version: UInt32) {
        self.pid = pid
        self.version = version
    }

    public init?(socket fd: Int32) {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else {
            return nil
        }
        self.init(pid: Int32(bitPattern: token.val.5), version: token.val.7)
    }
}

public enum LocalAgentFileTransfer {
    public static let feature = "file_transfer2"
    public static let folderName = "agent-transfer"
    public static let threshold = 256 * 1024
    public static let chunkSize = 1 << 20
    public static let maxAge: TimeInterval = 8 * 60
    public static let clockSkew: TimeInterval = 60
    public static let sweepInterval: TimeInterval = 5 * 60
    public static let reliefThreshold = 4 * 1024 * 1024
    public static let maxTransfers = 4
    public static let unreadable = "the file couldn't be read for Dictator"
    public static let refused = "parameters can't name transferred files"

    private static let lock = NSLock()
    private static var acceptingPeers: [LocalAgentPeerIdentity: Bool] = [:]
    private static var configuredFolder: LocalAgentTransferFolder??
    private static var sweeper: DispatchSourceTimer?
    private static var reliefPending = false

    public static var folder: LocalAgentTransferFolder? {
        get {
            lock.lock()
            defer { lock.unlock() }
            if let configuredFolder {
                return configuredFolder
            }
            let resolved = defaultFolder()
            configuredFolder = .some(resolved)
            return resolved
        }
        set {
            lock.lock()
            configuredFolder = .some(newValue)
            lock.unlock()
        }
    }

    static func defaultFolder() -> LocalAgentTransferFolder? {
        if let home = LocalAgentClient.harnessHomeOverride {
            return LocalAgentTransferFolder(url: URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent(folderName, isDirectory: true))
        }
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LocalAgentClient.appGroup) else {
            return nil
        }
        return LocalAgentTransferFolder(url: group.appendingPathComponent(folderName, isDirectory: true))
    }

    public static func note(peer: LocalAgentPeerIdentity?, features: Any?) {
        guard let peer else {
            return
        }
        let accepts = (features as? [String])?.contains(feature) ?? false
        lock.lock()
        if acceptingPeers.count > 16 {
            acceptingPeers.removeAll()
        }
        acceptingPeers[peer] = accepts
        lock.unlock()
    }

    public static func accepts(peer: LocalAgentPeerIdentity?) -> Bool {
        guard let peer else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        return acceptingPeers[peer] ?? false
    }

    public static func forgetPeers() {
        lock.lock()
        acceptingPeers.removeAll()
        lock.unlock()
    }

    public static func startSweeping() {
        lock.lock()
        guard sweeper == nil else {
            lock.unlock()
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now(), repeating: sweepInterval, leeway: .seconds(30))
        timer.setEventHandler {
            folder?.sweep()
        }
        sweeper = timer
        lock.unlock()
        timer.resume()
    }

    public static func relieve(after bytes: Int) {
        guard bytes >= reliefThreshold else {
            return
        }
        lock.lock()
        guard !reliefPending else {
            lock.unlock()
            return
        }
        reliefPending = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
            lock.lock()
            reliefPending = false
            lock.unlock()
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    public static func bytes(_ value: Any?) -> Data? {
        switch value {
        case let data as Data:
            return data
        case let encoded as String:
            guard let data = Data(base64Encoded: encoded) else {
                return nil
            }
            relieve(after: data.count)
            return data
        default:
            return nil
        }
    }

    public static func containsReference(_ value: Any?, depth: Int = 0) -> Bool {
        if LocalAgentTransferRef.looksLikeRef(value) {
            return true
        }
        guard depth < 8 else {
            return false
        }
        switch value {
        case let object as [String: Any]:
            return object.values.contains { containsReference($0, depth: depth + 1) }
        case let list as [Any]:
            return list.contains { containsReference($0, depth: depth + 1) }
        default:
            return false
        }
    }

    static func take(_ object: inout [String: Any], key: String, folder explicit: LocalAgentTransferFolder?) -> LocalAgentTransferError? {
        guard LocalAgentTransferRef.looksLikeRef(object[key]) else {
            return nil
        }
        guard let ref = LocalAgentTransferRef(object[key]) else {
            return .malformed
        }
        guard let folder = explicit ?? folder else {
            return .unavailable
        }
        startSweeping()
        switch folder.data(ref, limit: LocalAgentTransferRef.maximumBytes) {
        case let .success(data):
            object[key] = data
            relieve(after: data.count)
            return nil
        case let .failure(problem):
            return problem
        }
    }

    public static func resolveActionParams(_ params: [String: Any], folder explicit: LocalAgentTransferFolder? = nil) -> Result<[String: Any], LocalAgentTransferError> {
        var resolved = params
        if let problem = take(&resolved, key: "data", folder: explicit) {
            return .failure(problem)
        }
        return containsReference(resolved) ? .failure(.malformed) : .success(resolved)
    }

    public static func resolveEventParams(_ params: [String: Any], folder explicit: LocalAgentTransferFolder? = nil) -> Result<[String: Any], LocalAgentTransferError> {
        var resolved = params
        if var file = resolved["file"] as? [String: Any] {
            if let problem = take(&file, key: "data", folder: explicit) {
                return .failure(problem)
            }
            resolved["file"] = file
        }
        return containsReference(resolved) ? .failure(.malformed) : .success(resolved)
    }

    static func containsPayload(_ value: Any, depth: Int = 0) -> Bool {
        switch value {
        case is LocalAgentPayload:
            return true
        case let object as [String: Any]:
            return depth < 6 && object.values.contains { containsPayload($0, depth: depth + 1) }
        case let list as [Any]:
            return depth < 6 && list.contains { containsPayload($0, depth: depth + 1) }
        default:
            return false
        }
    }

    public static func isValidJSON(_ value: Any) -> Bool {
        guard containsPayload(value) else {
            return JSONSerialization.isValidJSONObject(["value": value])
        }
        var probe = Materialized()
        guard let stubbed = probe.replace(value, path: [], with: { _, _ in "" }) else {
            return false
        }
        return JSONSerialization.isValidJSONObject(["value": stubbed])
    }

    public struct Materialized {
        public var files: [String] = []
        public var bytes = 0

        mutating func replace(_ value: Any, path: [Any], with transform: (LocalAgentPayload, [Any]) -> Any?) -> Any? {
            switch value {
            case let payload as LocalAgentPayload:
                bytes += payload.count
                return transform(payload, path)
            case let object as [String: Any]:
                guard path.count < 6 else {
                    return object
                }
                var result: [String: Any] = [:]
                for (key, item) in object {
                    guard let replaced = replace(item, path: path + [key], with: transform) else {
                        return nil
                    }
                    result[key] = replaced
                }
                return result
            case let list as [Any]:
                guard path.count < 6 else {
                    return list
                }
                var result: [Any] = []
                result.reserveCapacity(list.count)
                for (index, item) in list.enumerated() {
                    guard let replaced = replace(item, path: path + [index], with: transform) else {
                        return nil
                    }
                    result.append(replaced)
                }
                return result
            default:
                return value
            }
        }
    }

    public static func encode(_ json: [String: Any], folder: LocalAgentTransferFolder?, declaringUnder declared: String? = nil, threshold: Int = LocalAgentFileTransfer.threshold) -> (body: Data, materialized: Materialized)? {
        var materialized = Materialized()
        guard containsPayload(json) else {
            guard JSONSerialization.isValidJSONObject(json), let body = try? JSONSerialization.data(withJSONObject: json) else {
                return nil
            }
            return (body, materialized)
        }
        let marker = "telegram-payload-" + UUID().uuidString.lowercased() + "-"
        var written: [String] = []
        var declarations: [[String: Any]] = []
        var inline: [LocalAgentPayload] = []
        let replaced = materialized.replace(json, path: []) { payload, path -> Any? in
            if let folder, payload.count >= threshold, written.count < maxTransfers, let ref = folder.write(payload) {
                written.append(ref.name)
                if let declared, let first = path.first as? String, first == declared {
                    var declaration = ref.json
                    declaration["path"] = Array(path.dropFirst())
                    declarations.append(declaration)
                    return NSNull()
                }
                return ref.json
            }
            inline.append(payload)
            return marker + String(inline.count - 1)
        }
        materialized.files = written
        let discard = {
            for name in written {
                folder?.remove(name)
            }
        }
        guard var object = replaced as? [String: Any] else {
            discard()
            return nil
        }
        if !declarations.isEmpty {
            object["transfers"] = declarations
        }
        guard JSONSerialization.isValidJSONObject(object), let json = try? JSONSerialization.data(withJSONObject: object) else {
            discard()
            return nil
        }
        if !written.isEmpty {
            startSweeping()
        }
        guard !inline.isEmpty else {
            return (json, materialized)
        }
        var places: [(range: Range<Data.Index>, payload: LocalAgentPayload)] = []
        for (index, payload) in inline.enumerated() {
            guard let range = json.range(of: Data("\"\(marker)\(index)\"".utf8)) else {
                discard()
                return nil
            }
            places.append((range, payload))
        }
        places.sort { $0.range.lowerBound < $1.range.lowerBound }
        var body = Data(capacity: json.count + places.reduce(0) { $0 + ($1.payload.count + 2) / 3 * 4 })
        var cursor = json.startIndex
        for place in places {
            body.append(json[cursor ..< place.range.lowerBound])
            body.append(UInt8(ascii: "\""))
            guard place.payload.appendBase64(to: &body) else {
                discard()
                return nil
            }
            body.append(UInt8(ascii: "\""))
            cursor = place.range.upperBound
        }
        body.append(json[cursor...])
        return (body, materialized)
    }
}
