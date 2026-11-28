import Foundation
import Darwin
@_implementationOnly import SQLite3

private final class DocumentPoisonStore {
    private let file: URL
    private let build: String
    private var database: OpaquePointer?
    private var lookup: OpaquePointer?
    private var insert: OpaquePointer?
    private var any: OpaquePointer?

    init(file: URL, build: String) {
        self.file = file
        self.build = build
    }

    private var damaged = false
    private var recreated = false

    private func openIfNeeded() -> Bool {
        if database != nil, lookup != nil, insert != nil, any != nil { return true }
        if damaged, !recreated {
            recreated = true
            damaged = false
            removeStore()
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch { return false }
        guard let directory = realpath(file.deletingLastPathComponent().path, nil) else { return false }
        let path = String(cString: directory) + "/" + file.lastPathComponent
        free(directory)
        if !recreated, Self.isSymbolicLink(path) {
            recreated = true
            removeStore()
        }
        guard sqlite3_open_v2(path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else { fail(); return false }
        sqlite3_busy_timeout(database, 100)
        guard sqlite3_exec(database, "PRAGMA synchronous=FULL; CREATE TABLE IF NOT EXISTS poisoned (digest BLOB PRIMARY KEY CHECK(length(digest) = 32)); CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)", nil, nil, nil) == SQLITE_OK,
              resetForBuild(),
              sqlite3_prepare_v2(database, "SELECT 1 FROM poisoned WHERE digest = ?", -1, &lookup, nil) == SQLITE_OK,
              sqlite3_prepare_v2(database, "SELECT 1 FROM poisoned LIMIT 1", -1, &any, nil) == SQLITE_OK,
              sqlite3_prepare_v2(database, "INSERT OR IGNORE INTO poisoned (digest) VALUES (?)", -1, &insert, nil) == SQLITE_OK else { fail(); return false }
        return true
    }

    private static func isSymbolicLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & mode_t(S_IFMT) == mode_t(S_IFLNK)
    }

    private static func isDamage(_ code: Int32) -> Bool {
        let primary = code & 0xff
        return primary == SQLITE_CORRUPT || primary == SQLITE_NOTADB
    }

    private func fail() {
        let code = database.map { sqlite3_extended_errcode($0) } ?? SQLITE_CANTOPEN
        close()
        if Self.isDamage(code) {
            damaged = true
            if !recreated { _ = openIfNeeded() }
        }
    }

    private func noteStepFailure(_ code: Int32) {
        guard Self.isDamage(code) else { return }
        close()
        damaged = true
    }

    private func removeStore() {
        DocumentClient.log?("DocumentFailurePolicy recreating a damaged poison store")
        let path = file.path
        for suffix in ["", "-journal", "-wal", "-shm"] {
            unlink(path + suffix)
        }
    }

    private func resetForBuild() -> Bool {
        guard !build.isEmpty, let database else { return true }
        var select: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT value FROM meta WHERE key = 'build'", -1, &select, nil) == SQLITE_OK else { return false }
        var stored: String?
        if sqlite3_step(select) == SQLITE_ROW, let text = sqlite3_column_text(select, 0) {
            stored = String(cString: text)
        }
        sqlite3_finalize(select)
        guard stored != build else { return true }
        var update: OpaquePointer?
        guard sqlite3_exec(database, "BEGIN IMMEDIATE; DELETE FROM poisoned", nil, nil, nil) == SQLITE_OK,
              sqlite3_prepare_v2(database, "INSERT OR REPLACE INTO meta (key, value) VALUES ('build', ?)", -1, &update, nil) == SQLITE_OK else {
            sqlite3_exec(database, "ROLLBACK", nil, nil, nil)
            return false
        }
        defer { sqlite3_finalize(update) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(update, 1, build, -1, transient) == SQLITE_OK, sqlite3_step(update) == SQLITE_DONE,
              sqlite3_exec(database, "COMMIT", nil, nil, nil) == SQLITE_OK else {
            sqlite3_exec(database, "ROLLBACK", nil, nil, nil)
            return false
        }
        return true
    }

    private func close() {
        sqlite3_finalize(lookup)
        sqlite3_finalize(insert)
        sqlite3_finalize(any)
        sqlite3_close(database)
        lookup = nil
        insert = nil
        any = nil
        database = nil
    }

    deinit { close() }

    private static func isBusy(_ code: Int32) -> Bool {
        let primary = code & 0xff
        return primary == SQLITE_BUSY || primary == SQLITE_LOCKED
    }

    private func step(_ statement: OpaquePointer) -> Int32 {
        var result = sqlite3_step(statement)
        var attempts = 0
        while Self.isBusy(result), attempts < 2 {
            attempts += 1
            sqlite3_reset(statement)
            result = sqlite3_step(statement)
        }
        return result
    }

    func hasAnyPoison() -> Bool? {
        guard openIfNeeded(), let any else { return nil }
        let result = step(any)
        sqlite3_reset(any)
        switch result {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default:
            noteStepFailure(result)
            return nil
        }
    }

    func contains(_ key: Data) -> Bool? {
        guard openIfNeeded(), let lookup else { return nil }
        let result: Int32? = key.withUnsafeBytes {
            guard sqlite3_bind_blob(lookup, 1, $0.baseAddress, Int32($0.count), nil) == SQLITE_OK else { return nil }
            return step(lookup)
        }
        sqlite3_reset(lookup)
        sqlite3_clear_bindings(lookup)
        switch result {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        case let code?:
            noteStepFailure(code)
            return nil
        case nil: return nil
        }
    }

    func record(_ key: Data) -> Bool {
        guard openIfNeeded(), let insert else { return false }
        defer { sqlite3_reset(insert); sqlite3_clear_bindings(insert) }
        return key.withUnsafeBytes {
            sqlite3_bind_blob(insert, 1, $0.baseAddress, Int32($0.count), nil) == SQLITE_OK && sqlite3_step(insert) == SQLITE_DONE
        }
    }

    func recentKeys() -> [Data] {
        guard openIfNeeded() else { return [] }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT digest FROM poisoned ORDER BY rowid DESC LIMIT 4096", -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var result: [Data] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if sqlite3_column_bytes(statement, 0) == 32, let bytes = sqlite3_column_blob(statement, 0) {
                result.append(Data(bytes: bytes, count: 32))
            }
        }
        return result
    }
}

struct DocumentFailurePolicy {
    static let maximumEntries = 4096
    private var store: DocumentPoisonStore?
    private var poisoned = Set<Data>()
    private var order: [Data] = []
    private var volatilePoison = Set<Data>()
    private var nextSlot = 0

    static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram", isDirectory: true)
            .appendingPathComponent("DocumentService", isDirectory: true)
            .appendingPathComponent("poison-v1.bin")
    }

    init(file: URL? = nil, build: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "") {
        guard let file else { return }
        store = DocumentPoisonStore(file: file.appendingPathExtension("sqlite3"), build: build)
        let recent = store?.recentKeys() ?? []
        order = Array(recent.prefix(Self.maximumEntries).reversed())
        poisoned = Set(order)
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_size >= 1, info.st_size <= 1 + Self.maximumEntries * 32, (info.st_size - 1) % 32 == 0 else { return }
        var bytes = Data(count: Int(info.st_size))
        let count = bytes.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
        guard count == bytes.count, bytes[0] <= 1 else { return }
        for offset in stride(from: 1, to: bytes.count, by: 32) {
            record(Data(bytes[offset ..< offset + 32]))
        }
        if volatilePoison.isEmpty { unlink(file.path) }
    }

    func contains(_ key: Data) -> Bool {
        guard key.count == 32 else { return false }
        if volatilePoison.contains(key) {
            if store?.contains(key) == false { _ = store?.record(key) }
            return true
        }
        if poisoned.contains(key) { return true }
        guard let store else { return false }
        return store.contains(key) == true
    }

    var hasAnyPoison: Bool {
        if !poisoned.isEmpty || !volatilePoison.isEmpty { return true }
        guard let store else { return false }
        return store.hasAnyPoison() != false
    }

    mutating func record(_ key: Data) {
        guard key.count == 32 else { return }
        if let store {
            let pendingKeys = volatilePoison.contains(key) ? [key] : Array(volatilePoison.prefix(8))
            for pending in pendingKeys {
                guard store.record(pending) else { break }
                volatilePoison.remove(pending)
            }
        }
        guard !poisoned.contains(key), !volatilePoison.contains(key), store?.contains(key) != true else { return }
        if store?.record(key) != true { volatilePoison.insert(key) }
        poisoned.insert(key)
        if order.count == Self.maximumEntries {
            poisoned.remove(order[nextSlot])
            order[nextSlot] = key
            nextSlot = (nextSlot + 1) % Self.maximumEntries
        } else {
            order.append(key)
        }
    }
}
