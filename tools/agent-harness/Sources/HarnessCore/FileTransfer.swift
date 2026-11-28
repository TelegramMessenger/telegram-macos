import CommonCrypto
import CryptoKit
import Foundation

public struct TransferRef: Equatable {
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
        guard let object = value as? [String: Any], Set(object.keys) == TransferRef.keys else {
            return nil
        }
        self.init(fields: object)
    }

    init?(fields object: [String: Any]) {
        guard let name = object["file"] as? String, let number = object["bytes"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let sha256 = object["sha256"] as? String, let key = (object["key"] as? String).flatMap({ Data(base64Encoded: $0) }), let iv = (object["iv"] as? String).flatMap({ Data(base64Encoded: $0) }) else {
            return nil
        }
        let bytes = number.int64Value
        guard TransferRef.isValidName(name), bytes >= 0, bytes <= Int64(FileTransfer.maximumBytes), Double(bytes) == number.doubleValue, TransferRef.isHex(sha256, length: 64), key.count == kCCKeySizeAES256, iv.count == kCCBlockSizeAES128 else {
            return nil
        }
        self.init(name: name, bytes: Int(bytes), sha256: sha256, key: key, iv: iv)
    }

    public var json: [String: Any] {
        return ["file": name, "bytes": bytes, "sha256": sha256, "key": key.base64EncodedString(), "iv": iv.base64EncodedString()]
    }

    public static func isValidName(_ name: String) -> Bool {
        return isHex(name, length: 32)
    }

    static func isHex(_ text: String, length: Int) -> Bool {
        return text.utf8.count == length && text.utf8.allSatisfy { (48 ... 57).contains($0) || (97 ... 102).contains($0) }
    }

    static func looksLikeRef(_ value: Any?) -> Bool {
        guard let object = value as? [String: Any] else {
            return false
        }
        return object["file"] != nil && object["sha256"] != nil
    }
}

public struct TransferDeclaration: Equatable {
    public enum Step: Equatable {
        case key(String)
        case index(Int)
    }

    public let path: [Step]
    public let ref: TransferRef

    public static let maximumCount = 4
    public static let maximumDepth = 6

    public static func parse(_ value: Any?) -> Result<[TransferDeclaration], HarnessFailure> {
        guard let items = value as? [Any], !items.isEmpty, items.count <= maximumCount else {
            return .failure(HarnessFailure("transfers must be a list of at most \(maximumCount) files"))
        }
        var declarations: [TransferDeclaration] = []
        var total = 0
        for item in items {
            guard var object = item as? [String: Any], let rawPath = object.removeValue(forKey: "path") as? [Any], !rawPath.isEmpty, rawPath.count <= maximumDepth, Set(object.keys) == TransferRef.keys, let ref = TransferRef(fields: object) else {
                return .failure(HarnessFailure("a transferred file is declared wrongly"))
            }
            var path: [Step] = []
            for step in rawPath {
                if let key = step as? String, !key.isEmpty, key.utf8.count <= 64 {
                    path.append(.key(key))
                } else if let number = step as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.intValue >= 0, number.intValue < 1000, Double(number.intValue) == number.doubleValue {
                    path.append(.index(number.intValue))
                } else {
                    return .failure(HarnessFailure("a transferred file is declared wrongly"))
                }
            }
            guard ref.bytes <= FileTransfer.maximumBytes - total else {
                return .failure(HarnessFailure("transferred files are at most \(FileTransfer.maximumBytes / (1024 * 1024)) MB per result"))
            }
            total += ref.bytes
            guard !declarations.contains(where: { $0.path == path || $0.ref.name == ref.name }) else {
                return .failure(HarnessFailure("a transferred file is declared twice"))
            }
            declarations.append(TransferDeclaration(path: path, ref: ref))
        }
        return .success(declarations)
    }

    static func placing(_ marker: String, in value: Any, at path: ArraySlice<Step>) -> Any? {
        guard let step = path.first else {
            return value is NSNull ? marker : nil
        }
        switch step {
        case let .key(key):
            guard var object = value as? [String: Any], let inner = object[key], let placed = placing(marker, in: inner, at: path.dropFirst()) else {
                return nil
            }
            object[key] = placed
            return object
        case let .index(index):
            guard var list = value as? [Any], index < list.count, let placed = placing(marker, in: list[index], at: path.dropFirst()) else {
                return nil
            }
            list[index] = placed
            return list
        }
    }
}

final class TransferCipher {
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

    static func randomBytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
    }
}

public final class FileTransfer {
    public static let feature = "file_transfer2"
    public static let folderName = "agent-transfer"
    public static let threshold = 256 * 1024
    public static let maximumBytes = 40 * 1024 * 1024
    public static let chunkSize = 1 << 20
    public static let maxAge: TimeInterval = 8 * 60
    public static let clockSkew: TimeInterval = 60
    public static let sweepInterval: TimeInterval = 5 * 60
    public static let reliefThreshold = 4 * 1024 * 1024
    public static let fileActions: Set<String> = ["download_media", "profile_photo", "screenshot"]

    public let directory: URL
    private let lock = NSLock()
    private var sweeper: DispatchSourceTimer?
    private var excluded = false
    private static let reliefLock = NSLock()
    private static var reliefPending = false

    public init(directory: URL) {
        self.directory = directory
    }

    deinit {
        sweeper?.cancel()
    }

    public static func standard(paths: HarnessPaths, home: URL = FileManager.default.homeDirectoryForCurrentUser, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> FileTransfer? {
        guard paths.isStandardRoot else {
            return FileTransfer(directory: paths.root.appendingPathComponent(folderName, isDirectory: true))
        }
        let group = home
            .appendingPathComponent("Library/Group Containers", isDirectory: true)
            .appendingPathComponent(HarnessPaths.telegramAppGroup, isDirectory: true)
        guard exists(group.path) else {
            return nil
        }
        return FileTransfer(directory: group.appendingPathComponent(folderName, isDirectory: true))
    }

    func openDirectory(create: Bool) -> Int32? {
        let path = directory.path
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

    private func excludeFromBackup() {
        lock.lock()
        let fresh = !excluded
        excluded = true
        lock.unlock()
        guard fresh else {
            return
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = directory
        try? target.setResourceValues(values)
    }

    static func randomName() -> String {
        return TransferCipher.randomBytes(16).map { String(format: "%02x", $0) }.joined()
    }

    public func write(chunks produce: ((UnsafeRawBufferPointer) -> Bool) -> Bool) -> TransferRef? {
        let key = TransferCipher.randomBytes(kCCKeySizeAES256)
        let iv = TransferCipher.randomBytes(kCCBlockSizeAES128)
        guard let cipher = TransferCipher(key: key, iv: iv), let folder = openDirectory(create: true) else {
            return nil
        }
        defer { close(folder) }
        let name = FileTransfer.randomName()
        let fd = openat(folder, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            return nil
        }
        fchmod(fd, 0o600)
        var hasher = SHA256()
        var total = 0
        var sealed = UnsafeMutableRawPointer.allocate(byteCount: FileTransfer.chunkSize, alignment: 16)
        var capacity = FileTransfer.chunkSize
        defer { sealed.deallocate() }
        let produced = produce { chunk in
            total += chunk.count
            guard total <= FileTransfer.maximumBytes else {
                return false
            }
            hasher.update(bufferPointer: chunk)
            if chunk.count > capacity {
                sealed.deallocate()
                sealed = UnsafeMutableRawPointer.allocate(byteCount: chunk.count, alignment: 16)
                capacity = chunk.count
            }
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
        guard produced, closed else {
            unlinkat(folder, name, 0)
            return nil
        }
        return TransferRef(name: name, bytes: total, sha256: FileTransfer.hex(hasher.finalize()), key: key, iv: iv)
    }

    public func write(_ data: Data) -> TransferRef? {
        return write { sink in
            data.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let end = min(raw.count, offset + FileTransfer.chunkSize)
                    guard sink(UnsafeRawBufferPointer(rebasing: raw[offset ..< end])) else {
                        return false
                    }
                    offset = end
                }
                return true
            }
        }
    }

    public func write(base64 text: String) -> TransferRef? {
        return write(base64: text as NSString)
    }

    public func write(base64 string: NSString) -> TransferRef? {
        let step = FileTransfer.chunkSize / 3 * 4
        let length = string.length
        return write { sink in
            var buffer = [UInt8](repeating: 0, count: step)
            var location = 0
            while location < length {
                var used = 0
                var rest = NSRange(location: 0, length: 0)
                let range = NSRange(location: location, length: min(step, length - location))
                guard string.getBytes(&buffer, maxLength: step, usedLength: &used, encoding: String.Encoding.ascii.rawValue, options: [], range: range, remaining: &rest), used == range.length else {
                    return false
                }
                location += used
                let written = autoreleasepool { () -> Bool in
                    guard let decoded = Data(base64Encoded: Data(buffer[0 ..< used])) else {
                        return false
                    }
                    return decoded.withUnsafeBytes { sink($0) }
                }
                guard written else {
                    return false
                }
            }
            return true
        }
    }

    public func read(_ ref: TransferRef, limit: Int, consume: Bool = true, into sink: (UnsafeRawBufferPointer) -> Bool) -> HarnessFailure? {
        guard TransferRef.isValidName(ref.name), let cipher = TransferCipher(key: ref.key, iv: ref.iv) else {
            return HarnessFailure("the transferred file is declared wrongly")
        }
        guard ref.bytes <= min(limit, FileTransfer.maximumBytes) else {
            if consume {
                remove(ref.name)
            }
            return HarnessFailure("the transferred file is larger than \(min(limit, FileTransfer.maximumBytes) / (1024 * 1024)) MB")
        }
        guard let folder = openDirectory(create: false) else {
            return HarnessFailure("the shared transfer folder isn't available")
        }
        defer { close(folder) }
        let fd = openat(folder, ref.name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            let link = errno == ELOOP
            if consume {
                unlinkat(folder, ref.name, 0)
            }
            return HarnessFailure(link ? "the transferred file is not a plain file" : "the transferred file is missing")
        }
        defer { close(fd) }
        var info = stat()
        let checked = fstat(fd, &info) == 0
        if consume {
            unlinkat(folder, ref.name, 0)
        }
        guard checked, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1, info.st_uid == getuid() else {
            return HarnessFailure("the transferred file is not a plain file")
        }
        guard Int64(info.st_size) == Int64(ref.bytes) else {
            return HarnessFailure("the transferred file has the wrong size")
        }
        var hasher = SHA256()
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: FileTransfer.chunkSize, alignment: 16)
        let plain = UnsafeMutableRawPointer.allocate(byteCount: FileTransfer.chunkSize, alignment: 16)
        defer {
            buffer.deallocate()
            plain.deallocate()
        }
        var total = 0
        while true {
            let count = Darwin.read(fd, buffer, FileTransfer.chunkSize)
            if count < 0 && errno == EINTR {
                continue
            }
            if count < 0 {
                return HarnessFailure("the transferred file couldn't be read")
            }
            if count == 0 {
                break
            }
            total += count
            if total > ref.bytes {
                return HarnessFailure("the transferred file has the wrong size")
            }
            guard cipher.apply(UnsafeRawBufferPointer(start: buffer, count: count), into: plain) else {
                return HarnessFailure("the transferred file couldn't be read")
            }
            let chunk = UnsafeRawBufferPointer(start: plain, count: count)
            hasher.update(bufferPointer: chunk)
            guard sink(chunk) else {
                return HarnessFailure("the transferred file couldn't be passed on")
            }
        }
        guard total == ref.bytes else {
            return HarnessFailure("the transferred file has the wrong size")
        }
        guard FileTransfer.hex(hasher.finalize()) == ref.sha256 else {
            return HarnessFailure("the transferred file didn't arrive intact")
        }
        return nil
    }

    public func data(_ ref: TransferRef, limit: Int = FileTransfer.maximumBytes, consume: Bool = true) -> Result<Data, HarnessFailure> {
        var result = Data(capacity: min(ref.bytes, limit, FileTransfer.maximumBytes))
        if let failure = read(ref, limit: limit, consume: consume, into: { result.append($0.bindMemory(to: UInt8.self)); return true }) {
            return .failure(failure)
        }
        FileTransfer.relieve(after: result.count)
        return .success(result)
    }

    public func base64(_ ref: TransferRef, limit: Int = FileTransfer.maximumBytes) -> Result<Data, HarnessFailure> {
        var encoded = Data(capacity: (min(ref.bytes, limit, FileTransfer.maximumBytes) + 2) / 3 * 4)
        if let failure = appendBase64(ref, limit: limit, consume: true, to: &encoded) {
            return .failure(failure)
        }
        return .success(encoded)
    }

    func appendBase64(_ ref: TransferRef, limit: Int, consume: Bool, to output: inout Data) -> HarnessFailure? {
        var carry: [UInt8] = []
        var staging = Data(capacity: FileTransfer.chunkSize + 2)
        let failure = read(ref, limit: limit, consume: consume) { chunk in
            autoreleasepool {
                staging.removeAll(keepingCapacity: true)
                staging.append(contentsOf: carry)
                staging.append(chunk.bindMemory(to: UInt8.self))
                let whole = staging.count / 3 * 3
                carry = Array(staging[whole...])
                if whole > 0 {
                    output.append(staging.prefix(whole).base64EncodedData())
                }
            }
            return true
        }
        if failure == nil, !carry.isEmpty {
            output.append(Data(carry).base64EncodedData())
        }
        return failure
    }

    public func remove(_ name: String) {
        guard TransferRef.isValidName(name), let folder = openDirectory(create: false) else {
            return
        }
        unlinkat(folder, name, 0)
        close(folder)
    }

    @discardableResult
    public func sweep(olderThan age: TimeInterval = FileTransfer.maxAge, now: Date = Date()) -> Int {
        guard let folder = openDirectory(create: false) else {
            return 0
        }
        defer { close(folder) }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return 0
        }
        var removed = 0
        for name in names {
            var info = stat()
            guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0, (info.st_mode & S_IFMT) != S_IFDIR else {
                continue
            }
            let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
            let elapsed = now.timeIntervalSince(modified)
            if elapsed > age || elapsed < -FileTransfer.clockSkew || !TransferRef.isValidName(name) {
                if unlinkat(folder, name, 0) == 0 {
                    removed += 1
                }
            }
        }
        return removed
    }

    public func startSweeping(journal: Journal? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard sweeper == nil else {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now(), repeating: FileTransfer.sweepInterval, leeway: .seconds(30))
        timer.setEventHandler { [weak self] in
            guard let self else {
                return
            }
            let removed = self.sweep()
            if removed > 0 {
                journal?.log("transfer", "removed \(removed) leftover transfer file(s)")
            }
        }
        sweeper = timer
        timer.resume()
    }

    public static func relieve(after bytes: Int) {
        guard bytes >= reliefThreshold else {
            return
        }
        reliefLock.lock()
        guard !reliefPending else {
            reliefLock.unlock()
            return
        }
        reliefPending = true
        reliefLock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
            reliefLock.lock()
            reliefPending = false
            reliefLock.unlock()
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func containsReference(_ value: Any?, depth: Int = 0) -> Bool {
        if TransferRef.looksLikeRef(value) {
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

    public static func payload(_ value: Any?, transfer: FileTransfer?, limit: Int = FileTransfer.maximumBytes) -> Result<Data?, HarnessFailure> {
        switch value {
        case nil, is NSNull:
            return .success(nil)
        case let encoded as String:
            guard let data = Data(base64Encoded: encoded) else {
                return .failure(HarnessFailure("expected base64 data"))
            }
            relieve(after: data.count)
            return .success(data)
        default:
            guard let ref = TransferRef(value) else {
                return .failure(HarnessFailure("expected base64 data or a transferred file"))
            }
            guard let transfer else {
                return .failure(HarnessFailure("this Dictator has no shared transfer folder"))
            }
            return transfer.data(ref, limit: limit).map { Optional($0) }
        }
    }

    public func offload(_ object: inout [String: Any], key: String = "data", threshold: Int = FileTransfer.threshold) -> String? {
        guard let text = object[key] as? NSString else {
            return nil
        }
        let length = text.length
        guard length >= threshold / 3 * 4, length <= (FileTransfer.maximumBytes + 2) / 3 * 4 else {
            return nil
        }
        guard let ref = write(base64: text) else {
            return nil
        }
        object[key] = ref.json
        return ref.name
    }

    public func offloadParams(_ params: inout [String: Any], threshold: Int = FileTransfer.threshold) -> [String] {
        var names: [String] = []
        if let name = offload(&params, threshold: threshold) {
            names.append(name)
        }
        if var file = params["file"] as? [String: Any], let name = offload(&file, threshold: threshold) {
            params["file"] = file
            names.append(name)
        }
        return names
    }

    public func inlineParams(_ paramsJSON: Data) -> Data? {
        guard var params = (try? JSONSerialization.jsonObject(with: paramsJSON)) as? [String: Any] else {
            return nil
        }
        func inline(_ object: inout [String: Any]) -> Bool {
            guard TransferRef.looksLikeRef(object["data"]) else {
                return true
            }
            guard let ref = TransferRef(object["data"]), case let .success(data) = self.data(ref, consume: false) else {
                return false
            }
            object["data"] = data.base64EncodedString()
            return true
        }
        guard inline(&params) else {
            return nil
        }
        if var file = params["file"] as? [String: Any] {
            guard inline(&file) else {
                return nil
            }
            params["file"] = file
        }
        return try? JSONSerialization.data(withJSONObject: params)
    }

    public func resolveResult(_ result: Any, declarations: [TransferDeclaration]) -> Result<Data, HarnessFailure> {
        let discard = { declarations.forEach { self.remove($0.ref.name) } }
        let marker = "dictator-transfer-" + UUID().uuidString.lowercased() + "-"
        var placed = result
        for (index, declaration) in declarations.enumerated() {
            guard let next = TransferDeclaration.placing(marker + String(index), in: placed, at: declaration.path[...]) else {
                discard()
                return .failure(HarnessFailure("a transferred file is declared where the result has no place for it"))
            }
            placed = next
        }
        guard JSONSerialization.isValidJSONObject(["value": placed]), let json = try? JSONSerialization.data(withJSONObject: placed, options: [.fragmentsAllowed]) else {
            discard()
            return .failure(HarnessFailure("the result is not JSON"))
        }
        var places: [(range: Range<Data.Index>, ref: TransferRef)] = []
        for (index, declaration) in declarations.enumerated() {
            guard let range = json.range(of: Data("\"\(marker)\(index)\"".utf8)) else {
                discard()
                return .failure(HarnessFailure("the transferred file couldn't be placed in the result"))
            }
            places.append((range, declaration.ref))
        }
        places.sort { $0.range.lowerBound < $1.range.lowerBound }
        let total = places.reduce(0) { $0 + $1.ref.bytes }
        var output = Data(capacity: json.count + (total + 2) / 3 * 4 + 4 * places.count)
        var cursor = json.startIndex
        for (index, place) in places.enumerated() {
            output.append(json[cursor ..< place.range.lowerBound])
            output.append(UInt8(ascii: "\""))
            if let failure = appendBase64(place.ref, limit: FileTransfer.maximumBytes, consume: true, to: &output) {
                places[(index + 1)...].forEach { remove($0.ref.name) }
                return .failure(failure)
            }
            output.append(UInt8(ascii: "\""))
            cursor = place.range.upperBound
        }
        output.append(json[cursor...])
        FileTransfer.relieve(after: total)
        return .success(output)
    }
}
