import Foundation

public enum HiddenSpaceError: Error, Equatable {
    case phraseTooShort
    case phraseInUse
    case noFreeSlot
    case slotChanged
    case headerUnavailable
    case lockUnavailable
    case randomUnavailable
    case cipherFailed
    case kdfFailed(Int32)
}

public final class HiddenSpaceSlot {
    public static let paddedPlaintextSize = 8192
    public static var paddedSealedSize: Int {
        return HiddenSpaceHeader.nonceSize + HiddenSpaceSlot.paddedPlaintextSize + HMACSHA256.length
    }

    public let index: Int
    public let directory: URL
    let salt: Data
    let rootSecret: SecretBytes
    let keys: HiddenSpaceSlotKeys

    init(index: Int, directory: URL, salt: Data, rootSecret: SecretBytes, keys: HiddenSpaceSlotKeys) {
        self.index = index
        self.directory = directory
        self.salt = salt
        self.rootSecret = rootSecret
        self.keys = keys
    }

    var lockURL: URL {
        return self.directory.deletingLastPathComponent().appendingPathComponent("lock", isDirectory: false)
    }

    public func writePaddedSealedFile(_ data: Data, name: String, label: String) throws {
        let chunk = HiddenSpaceSlot.paddedPlaintextSize
        let bucket = max(chunk, ((data.count + 4 + chunk - 1) / chunk) * chunk)
        var plaintext = Data(capacity: bucket)
        plaintext.append(contentsOf: HiddenSpaceCrypto.bigEndianBytes(UInt32(data.count)))
        plaintext.append(data)
        plaintext.append(try HiddenSpaceCrypto.randomData(count: bucket - plaintext.count))
        let sealed = try self.seal(plaintext, label: label)
        try HiddenSpaceStore.withExclusiveLock(at: self.lockURL) {
            try HiddenSpaceStore.replaceFile(at: self.directory.appendingPathComponent(name, isDirectory: false), with: sealed)
        }
    }

    public func scrubFile(name: String) throws {
        let url = self.directory.appendingPathComponent(name, isDirectory: false)
        try HiddenSpaceStore.withExclusiveLock(at: self.lockURL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), let size = (attributes[.size] as? NSNumber)?.intValue else {
                return
            }
            try HiddenSpaceStore.replaceFile(at: url, with: try HiddenSpaceCrypto.randomData(count: size))
        }
    }

    public func readPaddedSealedFile(name: String, label: String) -> Data? {
        guard let plaintext = self.readSealedBytes(name: name, label: label) else {
            return nil
        }
        let chunk = HiddenSpaceSlot.paddedPlaintextSize
        guard plaintext.count >= chunk, plaintext.count % chunk == 0 else {
            return Data(plaintext)
        }
        let length = plaintext[0 ..< 4].reduce(0) { ($0 << 8) | Int($1) }
        guard length <= plaintext.count - 4 else {
            return nil
        }
        return Data(plaintext[4 ..< 4 + length])
    }

    private static let derivedKeyInfo = [UInt8]("TGHS v1 key ".utf8)

    private static let sealedTagInfo = [UInt8]("TGHS v1 sealed".utf8)

    private func sealedKeys(label: String) -> HiddenSpaceSlotKeys {
        var info = HiddenSpaceSlot.derivedKeyInfo
        info.append(contentsOf: "sealed \(label)".utf8)
        var material = HiddenSpaceCrypto.hkdfSHA256Bytes(inputKey: self.rootSecret, salt: [], info: info, length: 64)
        defer {
            SecretBytes.wipe(&material)
        }
        return HiddenSpaceSlotKeys(encryption: SecretBytes(copyingBytes: material[0 ..< 32]), authentication: SecretBytes(copyingBytes: material[32 ..< 64]))
    }

    private static func sealedTag(keys: HiddenSpaceSlotKeys, label: String, nonce: [UInt8], ciphertext: [UInt8]) -> [UInt8] {
        let mac = HMACSHA256(key: keys.authentication)
        mac.update(sealedTagInfo)
        mac.update([UInt8](label.utf8))
        mac.update(bigEndian: UInt32(ciphertext.count))
        mac.update(nonce)
        mac.update(ciphertext)
        var tag = [UInt8]()
        mac.finalize(into: &tag)
        return tag
    }

    public func seal(_ data: Data, label: String) throws -> Data {
        let keys = self.sealedKeys(label: label)
        let nonce = try HiddenSpaceCrypto.randomBytes(count: HiddenSpaceHeader.nonceSize)
        let input = [UInt8](data)
        var ciphertext = [UInt8](repeating: 0, count: input.count)
        if !input.isEmpty {
            try HiddenSpaceCrypto.aes256CTR(key: keys.encryption, counter: nonce, input: input, output: &ciphertext)
        }
        var sealed = Data(capacity: nonce.count + ciphertext.count + HMACSHA256.length)
        sealed.append(contentsOf: nonce)
        sealed.append(contentsOf: ciphertext)
        sealed.append(contentsOf: HiddenSpaceSlot.sealedTag(keys: keys, label: label, nonce: nonce, ciphertext: ciphertext))
        return sealed
    }

    func openBytes(_ sealed: Data, label: String) -> [UInt8]? {
        let overhead = HiddenSpaceHeader.nonceSize + HMACSHA256.length
        guard sealed.count >= overhead else {
            return nil
        }
        let keys = self.sealedKeys(label: label)
        let start = sealed.startIndex
        let end = sealed.endIndex
        let nonce = [UInt8](sealed[start ..< start + HiddenSpaceHeader.nonceSize])
        let ciphertext = [UInt8](sealed[start + HiddenSpaceHeader.nonceSize ..< end - HMACSHA256.length])
        let storedTag = [UInt8](sealed[end - HMACSHA256.length ..< end])
        guard HiddenSpaceCrypto.constantTimeEqual(HiddenSpaceSlot.sealedTag(keys: keys, label: label, nonce: nonce, ciphertext: ciphertext), storedTag) else {
            return nil
        }
        var plaintext = [UInt8](repeating: 0, count: ciphertext.count)
        if !ciphertext.isEmpty {
            guard (try? HiddenSpaceCrypto.aes256CTR(key: keys.encryption, counter: nonce, input: ciphertext, output: &plaintext)) != nil else {
                return nil
            }
        }
        return plaintext
    }

    private func readSealedBytes(name: String, label: String) -> [UInt8]? {
        let url = self.directory.appendingPathComponent(name, isDirectory: false)
        guard let sealed = try? Data(contentsOf: url) else {
            return nil
        }
        return self.openBytes(sealed, label: label)
    }
}

public enum HiddenSpaceCreation {
    case created(HiddenSpaceSlot)
    case existing(HiddenSpaceSlot)

    public var slot: HiddenSpaceSlot {
        switch self {
        case let .created(slot), let .existing(slot):
            return slot
        }
    }
}

public final class HiddenSpaceStore {
    private static let reservedName = "reserved"

    public let directory: URL
    let parameters: HiddenSpaceKDFParameters

    private let counterLock = NSLock()
    private var derivationCountValue = 0
    private var slotOpenCountValue = 0

    public init(directory: URL, parameters: HiddenSpaceKDFParameters = .standard) {
        self.directory = directory
        self.parameters = parameters
    }

    var headerURL: URL {
        return self.directory.appendingPathComponent("header", isDirectory: false)
    }

    var lockURL: URL {
        return self.directory.appendingPathComponent("lock", isDirectory: false)
    }

    var layoutURL: URL {
        return self.directory.appendingPathComponent("layout", isDirectory: false)
    }

    public var usesUniformSlots: Bool {
        return FileManager.default.fileExists(atPath: self.layoutURL.path)
    }

    public func legacyOccupiedSlots() throws -> Set<Int> {
        return try self.withExclusiveLock {
            guard let salt = self.readHeader()?.salt else {
                throw HiddenSpaceError.headerUnavailable
            }
            return Set((0 ..< HiddenSpaceHeader.slotCount).filter { !self.isEmptyDirectory(self.slotDirectory(salt: salt, index: $0)) })
        }
    }

    public func adoptUniformSlots() throws {
        try self.withExclusiveLock {
            if !FileManager.default.fileExists(atPath: self.layoutURL.path) {
                try HiddenSpaceStore.replaceFile(at: self.layoutURL, with: Data())
            }
        }
    }

    public func ensureSlotFiles(names: [String]) throws {
        guard self.usesUniformSlots else {
            return
        }
        try self.withExclusiveLock {
            guard let salt = self.readHeader()?.salt else {
                throw HiddenSpaceError.headerUnavailable
            }
            let fileManager = FileManager.default
            for index in 0 ..< HiddenSpaceHeader.slotCount {
                let directory = self.slotDirectory(salt: salt, index: index)
                if !fileManager.fileExists(atPath: directory.path) {
                    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                }
                let reserved = directory.appendingPathComponent(HiddenSpaceStore.reservedName, isDirectory: false)
                if !fileManager.fileExists(atPath: reserved.path) {
                    try HiddenSpaceStore.replaceFile(at: reserved, with: Data())
                }
                for name in names {
                    let url = directory.appendingPathComponent(name, isDirectory: false)
                    if !fileManager.fileExists(atPath: url.path) {
                        try HiddenSpaceStore.replaceFile(at: url, with: try HiddenSpaceCrypto.randomData(count: HiddenSpaceSlot.paddedSealedSize))
                    }
                }
            }
            var sizes: [String: [Int]] = [:]
            var present: [Int: Set<String>] = [:]
            for index in 0 ..< HiddenSpaceHeader.slotCount {
                let directory = self.slotDirectory(salt: salt, index: index)
                for name in (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [] where !name.hasPrefix(".") {
                    let size = ((try? fileManager.attributesOfItem(atPath: directory.appendingPathComponent(name).path))?[.size] as? NSNumber)?.intValue ?? 0
                    sizes[name, default: []].append(size)
                    present[index, default: []].insert(name)
                }
            }
            for index in 0 ..< HiddenSpaceHeader.slotCount {
                let directory = self.slotDirectory(salt: salt, index: index)
                for (name, known) in sizes where !(present[index]?.contains(name) ?? false) {
                    let size = known.randomElement() ?? 0
                    try HiddenSpaceStore.replaceFile(at: directory.appendingPathComponent(name, isDirectory: false), with: try HiddenSpaceCrypto.randomData(count: size))
                }
            }
        }
    }

    public func refreshSlotFiles() throws {
        guard self.usesUniformSlots else {
            return
        }
        try self.withExclusiveLock {
            guard var header = self.readHeader() else {
                throw HiddenSpaceError.headerUnavailable
            }
            let fileManager = FileManager.default
            for index in 0 ..< HiddenSpaceHeader.slotCount {
                let directory = self.slotDirectory(salt: header.salt, index: index)
                guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else {
                    continue
                }
                for name in names.sorted() where !name.hasPrefix(".") {
                    let url = directory.appendingPathComponent(name, isDirectory: false)
                    guard let data = try? Data(contentsOf: url, options: [.uncached]) else {
                        continue
                    }
                    try HiddenSpaceStore.replaceFile(at: url, with: data)
                }
            }
            try header.randomizePadding()
            try self.writeHeader(header)
        }
    }

    static func writeAllAndSync(_ descriptor: Int32, _ data: Data) -> Bool {
        var remaining = [UInt8](data)
        while !remaining.isEmpty {
            let result = write(descriptor, remaining, remaining.count)
            if result > 0 {
                remaining.removeFirst(Swift.min(result, remaining.count))
            } else if result < 0 && errno == EINTR {
                continue
            } else {
                return false
            }
        }
        #if canImport(Darwin)
        return fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0
        #else
        return fsync(descriptor) == 0
        #endif
    }

    static func replaceFile(at url: URL, with data: Data) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent)-\(UUID().uuidString)", isDirectory: false)
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw HiddenSpaceError.cipherFailed
        }
        let complete = HiddenSpaceStore.writeAllAndSync(descriptor, data)
        close(descriptor)
        guard complete, rename(temporary.path, url.path) == 0 else {
            unlink(temporary.path)
            throw HiddenSpaceError.cipherFailed
        }
    }

    var derivationCount: Int {
        self.counterLock.lock()
        defer { self.counterLock.unlock() }
        return self.derivationCountValue
    }

    var slotOpenCount: Int {
        self.counterLock.lock()
        defer { self.counterLock.unlock() }
        return self.slotOpenCountValue
    }

    public func revision() -> Data? {
        return self.readHeader().map(HiddenSpaceStore.revision(of:))
    }

    public func prepare() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var directoryURL = self.directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directoryURL.setResourceValues(values)
        try self.withExclusiveLock {
            let header: HiddenSpaceHeader
            if let existing = self.readHeader() {
                header = existing
            } else {
                if fileManager.fileExists(atPath: self.headerURL.path) {
                    let attributes = try? fileManager.attributesOfItem(atPath: self.headerURL.path)
                    let size = (attributes?[.size] as? NSNumber)?.intValue
                    guard let size = size, size != HiddenSpaceHeader.size else {
                        throw HiddenSpaceError.headerUnavailable
                    }
                }
                header = try HiddenSpaceHeader.random()
                try self.writeHeader(header)
            }
            for index in 0 ..< HiddenSpaceHeader.slotCount {
                let url = self.slotDirectory(salt: header.salt, index: index)
                if !fileManager.fileExists(atPath: url.path) {
                    try fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                }
                for name in (try? fileManager.contentsOfDirectory(atPath: url.path)) ?? [] where name.hasPrefix(".") {
                    try? fileManager.removeItem(at: url.appendingPathComponent(name))
                }
            }
            for name in (try? fileManager.contentsOfDirectory(atPath: self.directory.path)) ?? [] where name.hasPrefix(".") {
                try? fileManager.removeItem(at: self.directory.appendingPathComponent(name))
            }
        }
    }

    func evaluate(password: SecretBytes) -> (slot: HiddenSpaceSlot?, revision: Data?) {
        guard let header = self.readHeader() else {
            return (nil, nil)
        }
        let revision = HiddenSpaceStore.revision(of: header)
        guard let master = try? self.deriveMaster(password: password, salt: header.salt) else {
            return (nil, nil)
        }
        return (self.match(master: master, header: header), revision)
    }

    public func create(phrase: String, avoiding occupied: Set<Int>) throws -> HiddenSpaceCreation {
        guard let password = HiddenSpacePhrase.normalizedBytes(phrase) else {
            throw HiddenSpaceError.phraseTooShort
        }
        guard let salt = self.readHeader()?.salt else {
            throw HiddenSpaceError.headerUnavailable
        }
        let master = try self.deriveMaster(password: password, salt: salt)
        var leftovers: URL?
        defer {
            self.discard(leftovers)
        }
        return try self.withExclusiveLock {
            guard var header = self.readHeader(), header.salt == salt else {
                throw HiddenSpaceError.slotChanged
            }
            if let existing = self.match(master: master, header: header) {
                return .existing(existing)
            }
            let uniform = self.usesUniformSlots
            let free = (0 ..< HiddenSpaceHeader.slotCount).filter { index in
                !occupied.contains(index) && (uniform || self.isEmptyDirectory(self.slotDirectory(salt: salt, index: index)))
            }
            guard let index = free.randomElement() else {
                throw HiddenSpaceError.noFreeSlot
            }
            let rootSecret = try HiddenSpaceCrypto.randomSecret(count: HiddenSpaceHeader.rootSecretSize)
            let keys = HiddenSpaceHeader.slotKeys(master: master, salt: salt, index: index)
            header.setRecord(try HiddenSpaceHeader.seal(rootSecret: rootSecret, keys: keys, index: index), at: index)
            try header.randomizePadding()
            let directory = self.slotDirectory(salt: salt, index: index)
            leftovers = try self.emptyDirectory(directory)
            guard FileManager.default.createFile(atPath: directory.appendingPathComponent(HiddenSpaceStore.reservedName).path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw HiddenSpaceError.slotChanged
            }
            try self.writeHeader(header)
            return .created(HiddenSpaceSlot(index: index, directory: directory, salt: salt, rootSecret: rootSecret, keys: keys))
        }
    }

    public func changePhrase(of slot: HiddenSpaceSlot, to phrase: String) throws -> HiddenSpaceSlot {
        guard let password = HiddenSpacePhrase.normalizedBytes(phrase) else {
            throw HiddenSpaceError.phraseTooShort
        }
        let master = try self.deriveMaster(password: password, salt: slot.salt)
        return try self.withExclusiveLock {
            guard var header = self.readHeader(), header.salt == slot.salt, self.owns(slot, header: header) else {
                throw HiddenSpaceError.slotChanged
            }
            if let other = self.match(master: master, header: header) {
                if other.index == slot.index {
                    return other
                }
                throw HiddenSpaceError.phraseInUse
            }
            let keys = HiddenSpaceHeader.slotKeys(master: master, salt: slot.salt, index: slot.index)
            header.setRecord(try HiddenSpaceHeader.seal(rootSecret: slot.rootSecret, keys: keys, index: slot.index), at: slot.index)
            try header.randomizePadding()
            try self.writeHeader(header)
            return HiddenSpaceSlot(index: slot.index, directory: slot.directory, salt: slot.salt, rootSecret: slot.rootSecret, keys: keys)
        }
    }

    public func remove(_ slot: HiddenSpaceSlot) throws {
        var leftovers: URL?
        defer {
            self.discard(leftovers)
        }
        try self.withExclusiveLock {
            guard var header = self.readHeader(), header.salt == slot.salt, self.owns(slot, header: header) else {
                throw HiddenSpaceError.slotChanged
            }
            try header.randomizeRecord(at: slot.index)
            try header.randomizePadding()
            try self.writeHeader(header)
            leftovers = try self.emptyDirectory(slot.directory)
        }
    }

    func readHeader() -> HiddenSpaceHeader? {
        guard let data = try? Data(contentsOf: self.headerURL, options: [.uncached]) else {
            return nil
        }
        return HiddenSpaceHeader(bytes: data)
    }

    func slotDirectory(salt: Data, index: Int) -> URL {
        return self.directory.appendingPathComponent(HiddenSpaceHeader.directoryName(salt: salt, index: index), isDirectory: true)
    }

    private static func revision(of header: HiddenSpaceHeader) -> Data {
        return HiddenSpaceCrypto.sha256([header.bytes.prefix(HiddenSpaceHeader.paddingOffset)])
    }

    private func deriveMaster(password: SecretBytes, salt: Data) throws -> SecretBytes {
        self.counterLock.lock()
        self.derivationCountValue += 1
        self.counterLock.unlock()
        return try password.withBytes { password in
            try HiddenSpaceKDF.argon2id(password: password, salt: [UInt8](salt), parameters: self.parameters, length: 32)
        }
    }

    private func match(master: SecretBytes, header: HiddenSpaceHeader) -> HiddenSpaceSlot? {
        let salt = header.salt
        let saltBytes = [UInt8](salt)
        var found: HiddenSpaceSlot?
        for index in 0 ..< HiddenSpaceHeader.slotCount {
            let keys = HiddenSpaceHeader.slotKeys(master: master, salt: saltBytes, index: index)
            let rootSecret = HiddenSpaceHeader.open(record: header.record(at: index), keys: keys, index: index)
            self.counterLock.lock()
            self.slotOpenCountValue += 1
            self.counterLock.unlock()
            if let rootSecret = rootSecret, found == nil {
                found = HiddenSpaceSlot(index: index, directory: self.slotDirectory(salt: salt, index: index), salt: salt, rootSecret: rootSecret, keys: keys)
            }
        }
        return found
    }

    private func owns(_ slot: HiddenSpaceSlot, header: HiddenSpaceHeader) -> Bool {
        guard let rootSecret = HiddenSpaceHeader.open(record: header.record(at: slot.index), keys: slot.keys, index: slot.index) else {
            return false
        }
        return rootSecret.isEqual(to: slot.rootSecret)
    }

    private func withExclusiveLock<R>(_ body: () throws -> R) throws -> R {
        return try HiddenSpaceStore.withExclusiveLock(at: self.lockURL, body)
    }

    static func withExclusiveLock<R>(at lockURL: URL, _ body: () throws -> R) throws -> R {
        let descriptor = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw HiddenSpaceError.lockUnavailable
        }
        defer {
            close(descriptor)
        }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else {
                throw HiddenSpaceError.lockUnavailable
            }
        }
        defer {
            _ = flock(descriptor, LOCK_UN)
        }
        return try body()
    }

    private func writeHeader(_ header: HiddenSpaceHeader) throws {
        let temporary = self.directory.appendingPathComponent(".header-\(UUID().uuidString)", isDirectory: false)
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw HiddenSpaceError.headerUnavailable
        }
        let complete = HiddenSpaceStore.writeAllAndSync(descriptor, header.bytes)
        close(descriptor)
        guard complete, rename(temporary.path, self.headerURL.path) == 0 else {
            unlink(temporary.path)
            throw HiddenSpaceError.headerUnavailable
        }
        let directoryDescriptor = open(self.directory.path, O_RDONLY | O_CLOEXEC)
        if directoryDescriptor >= 0 {
            _ = fsync(directoryDescriptor)
            close(directoryDescriptor)
        }
    }

    private func isEmptyDirectory(_ url: URL) -> Bool {
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
            return !FileManager.default.fileExists(atPath: url.path)
        }
        return contents.isEmpty
    }

    private func emptyDirectory(_ url: URL) throws -> URL? {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            return nil
        }
        let contents = try fileManager.contentsOfDirectory(atPath: url.path)
        guard !contents.isEmpty else {
            return nil
        }
        let trash = self.directory.appendingPathComponent(".trash-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: trash, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for name in contents {
            try fileManager.moveItem(at: url.appendingPathComponent(name), to: trash.appendingPathComponent(name))
        }
        return trash
    }

    private func discard(_ url: URL?) {
        guard let url = url else {
            return
        }
        try? FileManager.default.removeItem(at: url)
    }
}
