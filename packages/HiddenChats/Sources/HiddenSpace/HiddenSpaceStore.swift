import Foundation
import PlatformServices

public enum HiddenSpaceError: Error, Equatable {
    case phraseTooShort
    case phraseInUse
    case noFreeSlot
    case slotChanged
    case headerUnavailable
    case randomUnavailable
    case cipherFailed
    case kdfFailed
}

public final class HiddenSpaceSlot {
    public static let paddedPlaintextSize = 8192
    public static var paddedSealedSize: Int {
        return HiddenSpaceHeader.nonceSize + HiddenSpaceSlot.paddedPlaintextSize + HiddenSpaceHeader.tagSize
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
        try PlatformFiles.withExclusiveLock(at: self.lockURL) {
            try HiddenSpaceStore.replaceFile(at: self.directory.appendingPathComponent(name, isDirectory: false), with: sealed)
        }
    }

    public func scrubFile(name: String) throws {
        let url = self.directory.appendingPathComponent(name, isDirectory: false)
        try PlatformFiles.withExclusiveLock(at: self.lockURL) {
            guard let size = HiddenSpaceStore.fileSize(at: url) else { return }
            try HiddenSpaceStore.replaceFile(at: url, with: try HiddenSpaceCrypto.randomData(count: size))
        }
    }

    public func readPaddedSealedFile(name: String, label: String) -> Data? {
        guard let plaintext = self.readSealedBytes(name: name, label: label) else { return nil }
        let chunk = HiddenSpaceSlot.paddedPlaintextSize
        guard plaintext.count >= chunk, plaintext.count % chunk == 0 else { return Data(plaintext) }
        let length = plaintext[0 ..< 4].reduce(0) { ($0 << 8) | Int($1) }
        return length <= plaintext.count - 4 ? Data(plaintext[4 ..< 4 + length]) : nil
    }

    private static let derivedKeyInfo = [UInt8]("TGHS v1 key ".utf8)

    private static let sealedTagInfo = [UInt8]("TGHS v1 sealed".utf8)

    private func sealedKeys(label: String) -> HiddenSpaceSlotKeys {
        HiddenSpaceSlotKeys.derive(from: self.rootSecret, info: HiddenSpaceSlot.derivedKeyInfo + [UInt8]("sealed \(label)".utf8))
    }

    private static func sealedTagHeader(label: String, length: Int) -> [UInt8] {
        sealedTagInfo + [UInt8](label.utf8) + HiddenSpaceCrypto.bigEndianBytes(UInt32(length))
    }

    public func seal(_ data: Data, label: String) throws -> Data {
        try HiddenSpaceCrypto.seal(plaintext: [UInt8](data), keys: self.sealedKeys(label: label), tagHeader: HiddenSpaceSlot.sealedTagHeader(label: label, length: data.count))
    }

    func openBytes(_ sealed: Data, label: String) -> [UInt8]? {
        HiddenSpaceCrypto.open(sealed, keys: self.sealedKeys(label: label)) { HiddenSpaceSlot.sealedTagHeader(label: label, length: $0) }
    }

    private func readSealedBytes(name: String, label: String) -> [UInt8]? {
        HiddenSpaceStore.contents(of: self.directory.appendingPathComponent(name, isDirectory: false)).flatMap { self.openBytes($0, label: label) }
    }
}

public enum HiddenSpaceCreation {
    case created(HiddenSpaceSlot)
    case existing(HiddenSpaceSlot)

    public var slot: HiddenSpaceSlot {
        switch self {
        case let .created(slot), let .existing(slot): return slot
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

    var headerURL: URL { self.directory.appendingPathComponent("header", isDirectory: false) }
    var lockURL: URL { self.directory.appendingPathComponent("lock", isDirectory: false) }
    var layoutURL: URL { self.directory.appendingPathComponent("layout", isDirectory: false) }
    public var usesUniformSlots: Bool { FileManager.default.fileExists(atPath: self.layoutURL.path) }

    public func legacyOccupiedSlots() throws -> Set<Int> {
        try self.withExclusiveLock {
            guard let salt = self.readHeader()?.salt else { throw HiddenSpaceError.headerUnavailable }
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
        guard self.usesUniformSlots else { return }
        try self.withExclusiveLock {
            guard let salt = self.readHeader()?.salt else { throw HiddenSpaceError.headerUnavailable }
            let fileManager = FileManager.default
            var sizes: [String: [Int]] = [:], present: [Int: Set<String>] = [:]
            for index in 0 ..< HiddenSpaceHeader.slotCount {
                let directory = self.slotDirectory(salt: salt, index: index)
                try Self.ensureDirectory(directory)
                let reserved = directory.appendingPathComponent(HiddenSpaceStore.reservedName, isDirectory: false)
                if !fileManager.fileExists(atPath: reserved.path) { try HiddenSpaceStore.replaceFile(at: reserved, with: Data()) }
                for name in names {
                    let url = directory.appendingPathComponent(name, isDirectory: false)
                    if !fileManager.fileExists(atPath: url.path) {
                        try HiddenSpaceStore.replaceFile(at: url, with: try HiddenSpaceCrypto.randomData(count: HiddenSpaceSlot.paddedSealedSize))
                    }
                }
                for name in Self.directoryEntries(in: directory, hidden: false) {
                    sizes[name, default: []].append(Self.fileSize(at: directory.appendingPathComponent(name)) ?? 0)
                    present[index, default: []].insert(name)
                }
            }
            for index in 0 ..< HiddenSpaceHeader.slotCount {
                let directory = self.slotDirectory(salt: salt, index: index)
                for (name, known) in sizes where !(present[index]?.contains(name) ?? false) {
                    try HiddenSpaceStore.replaceFile(at: directory.appendingPathComponent(name, isDirectory: false), with: try HiddenSpaceCrypto.randomData(count: known.randomElement() ?? 0))
                }
            }
        }
    }

    public func refreshSlotFiles() throws {
        guard self.usesUniformSlots else { return }
        try self.withExclusiveLock {
            guard var header = self.readHeader() else { throw HiddenSpaceError.headerUnavailable }
            for index in 0 ..< HiddenSpaceHeader.slotCount {
                let directory = self.slotDirectory(salt: header.salt, index: index)
                for name in Self.directoryEntries(in: directory, hidden: false).sorted() {
                    let url = directory.appendingPathComponent(name, isDirectory: false)
                    if let data = HiddenSpaceStore.contents(of: url) { try HiddenSpaceStore.replaceFile(at: url, with: data) }
                }
            }
            try self.commitHeader(&header)
        }
    }

    static func contents(of url: URL) -> Data? { PlatformFiles.contents(url, maximumLength: 1 << 26).map { Data($0) } }

    static func fileSize(at url: URL) -> Int? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue
    }

    private static func ensureDirectory(_ url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    private static func directoryEntries(in url: URL, hidden: Bool) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).filter { $0.hasPrefix(".") == hidden }
    }

    static func replaceFile(at url: URL, with data: Data) throws {
        let unfinished = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent)-\(UUID().uuidString)", isDirectory: false)
        guard PlatformFiles.create(unfinished, with: [UInt8](data)) else { throw HiddenSpaceError.cipherFailed }
        guard PlatformFiles.move(unfinished, over: url) else {
            PlatformFiles.remove(unfinished)
            throw HiddenSpaceError.cipherFailed
        }
    }

    var derivationCount: Int { self.counterLock.withLock { self.derivationCountValue } }
    var slotOpenCount: Int { self.counterLock.withLock { self.slotOpenCountValue } }
    public func revision() -> Data? { self.readHeader().map(HiddenSpaceStore.revision(of:)) }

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
                    guard let size = Self.fileSize(at: self.headerURL), size != HiddenSpaceHeader.size else { throw HiddenSpaceError.headerUnavailable }
                }
                header = try HiddenSpaceHeader.random()
                try self.writeHeader(header)
            }
            for index in 0 ..< HiddenSpaceHeader.slotCount {
                let url = self.slotDirectory(salt: header.salt, index: index)
                try Self.ensureDirectory(url)
                for name in Self.directoryEntries(in: url, hidden: true) { try? fileManager.removeItem(at: url.appendingPathComponent(name)) }
            }
            for name in Self.directoryEntries(in: self.directory, hidden: true) { try? fileManager.removeItem(at: self.directory.appendingPathComponent(name)) }
        }
    }

    func evaluate(password: SecretBytes) -> (slot: HiddenSpaceSlot?, revision: Data?) {
        guard let header = self.readHeader() else { return (nil, nil) }
        let revision = HiddenSpaceStore.revision(of: header)
        guard let master = try? self.deriveMaster(password: password, salt: header.salt) else { return (nil, nil) }
        return (self.match(master: master, header: header), revision)
    }

    public func create(phrase: String, avoiding occupied: Set<Int>) throws -> HiddenSpaceCreation {
        guard let password = HiddenSpacePhrase.normalizedBytes(phrase) else { throw HiddenSpaceError.phraseTooShort }
        guard let salt = self.readHeader()?.salt else { throw HiddenSpaceError.headerUnavailable }
        let master = try self.deriveMaster(password: password, salt: salt)
        var leftovers: URL?
        defer { self.discard(leftovers) }
        return try self.withExclusiveLock {
            guard var header = self.readHeader(), header.salt == salt else { throw HiddenSpaceError.slotChanged }
            if let existing = self.match(master: master, header: header) { return .existing(existing) }
            let uniform = self.usesUniformSlots
            let free = (0 ..< HiddenSpaceHeader.slotCount).filter { !occupied.contains($0) && (uniform || self.isEmptyDirectory(self.slotDirectory(salt: salt, index: $0))) }
            guard let index = free.randomElement() else { throw HiddenSpaceError.noFreeSlot }
            let rootSecret = try HiddenSpaceCrypto.randomSecret(count: HiddenSpaceHeader.rootSecretSize)
            let keys = HiddenSpaceHeader.slotKeys(master: master, salt: salt, index: index)
            header.setRecord(try HiddenSpaceHeader.seal(rootSecret: rootSecret, keys: keys, index: index), at: index)
            let directory = self.slotDirectory(salt: salt, index: index)
            try self.emptyDirectory(directory, into: &leftovers)
            guard FileManager.default.createFile(atPath: directory.appendingPathComponent(HiddenSpaceStore.reservedName).path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw HiddenSpaceError.slotChanged
            }
            try self.commitHeader(&header)
            return .created(HiddenSpaceSlot(index: index, directory: directory, salt: salt, rootSecret: rootSecret, keys: keys))
        }
    }

    public func changePhrase(of slot: HiddenSpaceSlot, to phrase: String) throws -> HiddenSpaceSlot {
        guard let password = HiddenSpacePhrase.normalizedBytes(phrase) else { throw HiddenSpaceError.phraseTooShort }
        let master = try self.deriveMaster(password: password, salt: slot.salt)
        return try self.withExclusiveLock {
            var header = try self.verifiedHeader(for: slot)
            if let other = self.match(master: master, header: header) {
                if other.index == slot.index { return other }
                throw HiddenSpaceError.phraseInUse
            }
            let keys = HiddenSpaceHeader.slotKeys(master: master, salt: slot.salt, index: slot.index)
            header.setRecord(try HiddenSpaceHeader.seal(rootSecret: slot.rootSecret, keys: keys, index: slot.index), at: slot.index)
            try self.commitHeader(&header)
            return HiddenSpaceSlot(index: slot.index, directory: slot.directory, salt: slot.salt, rootSecret: slot.rootSecret, keys: keys)
        }
    }

    public func remove(_ slot: HiddenSpaceSlot) throws {
        var leftovers: URL?
        defer { self.discard(leftovers) }
        try self.withExclusiveLock {
            var header = try self.verifiedHeader(for: slot)
            try header.randomizeRecord(at: slot.index)
            try self.commitHeader(&header)
            try self.emptyDirectory(slot.directory, into: &leftovers)
        }
    }

    private func verifiedHeader(for slot: HiddenSpaceSlot) throws -> HiddenSpaceHeader {
        guard let header = self.readHeader(), header.salt == slot.salt, self.owns(slot, header: header) else { throw HiddenSpaceError.slotChanged }
        return header
    }

    private func commitHeader(_ header: inout HiddenSpaceHeader) throws {
        try header.randomizePadding()
        try self.writeHeader(header)
    }

    func readHeader() -> HiddenSpaceHeader? { HiddenSpaceStore.contents(of: self.headerURL).flatMap(HiddenSpaceHeader.init) }

    func slotDirectory(salt: Data, index: Int) -> URL {
        self.directory.appendingPathComponent(HiddenSpaceHeader.directoryName(salt: salt, index: index), isDirectory: true)
    }

    private static func revision(of header: HiddenSpaceHeader) -> Data {
        HiddenSpaceCrypto.sha256([header.bytes.prefix(HiddenSpaceHeader.paddingOffset)])
    }

    private func deriveMaster(password: SecretBytes, salt: Data) throws -> SecretBytes {
        self.counterLock.withLock { self.derivationCountValue += 1 }
        return try password.withBytes { try HiddenSpaceKDF.argon2id(password: $0, salt: [UInt8](salt), parameters: self.parameters, length: 32) }
    }

    private func match(master: SecretBytes, header: HiddenSpaceHeader) -> HiddenSpaceSlot? {
        let salt = header.salt, saltBytes = [UInt8](salt)
        var found: HiddenSpaceSlot?
        for index in 0 ..< HiddenSpaceHeader.slotCount {
            let keys = HiddenSpaceHeader.slotKeys(master: master, salt: saltBytes, index: index)
            let rootSecret = HiddenSpaceHeader.open(record: header.record(at: index), keys: keys, index: index)
            self.counterLock.withLock { self.slotOpenCountValue += 1 }
            if let rootSecret, found == nil {
                found = HiddenSpaceSlot(index: index, directory: self.slotDirectory(salt: salt, index: index), salt: salt, rootSecret: rootSecret, keys: keys)
            }
        }
        return found
    }

    private func owns(_ slot: HiddenSpaceSlot, header: HiddenSpaceHeader) -> Bool {
        HiddenSpaceHeader.open(record: header.record(at: slot.index), keys: slot.keys, index: slot.index)?.isEqual(to: slot.rootSecret) == true
    }

    private func withExclusiveLock<R>(_ body: () throws -> R) throws -> R { try PlatformFiles.withExclusiveLock(at: self.lockURL, body) }

    private func writeHeader(_ header: HiddenSpaceHeader) throws {
        guard (try? HiddenSpaceStore.replaceFile(at: self.headerURL, with: header.bytes)) != nil else { throw HiddenSpaceError.headerUnavailable }
        _ = PlatformFiles.synchronize(self.directory)
    }

    private func isEmptyDirectory(_ url: URL) -> Bool {
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return !FileManager.default.fileExists(atPath: url.path) }
        return contents.isEmpty
    }

    private func emptyDirectory(_ url: URL, into leftovers: inout URL?) throws {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: url.path) {
            try Self.ensureDirectory(url)
            return
        }
        let contents = try fileManager.contentsOfDirectory(atPath: url.path)
        guard !contents.isEmpty else { return }
        let trash = self.directory.appendingPathComponent(".trash-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: trash, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        leftovers = trash
        let kept = contents.filter { !PlatformFiles.move(url.appendingPathComponent($0), over: trash.appendingPathComponent($0)) }
        guard kept.isEmpty else {
            throw HiddenSpaceError.slotChanged
        }
    }

    private func discard(_ url: URL?) {
        if let url { try? FileManager.default.removeItem(at: url) }
    }
}
