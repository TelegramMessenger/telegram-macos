import FocusFilterCore
import FocusFilterInfrastructure
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

enum FocusIntentStorage {
    static let lifecycle = FocusExtensionLifecycle.start()

    static func withRequest<Result>(_ work: () throws -> Result) rethrows -> Result {
        let request = lifecycle?.beginRequest()
        defer { request?.invalidate() }
        return try work()
    }

    private static func resolveLocation() throws -> FocusFilterStorageLocation {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "FocusAppGroup") as? String else {
            throw FocusStorageError.unavailable
        }
        let source = Bundle.main.object(forInfoDictionaryKey: "SOURCE") as? String
        return try FocusFilterStorageLocation.resolve(appGroupIdentifier: group, buildSource: source)
    }

    private static let catalogAccess = FocusIntentResource<() -> FocusCatalogAccessState> {
        let location = try resolveLocation()
        let reader = try FocusCatalogAccessReader(storageDirectory: location.catalogAccessDirectory, extensionBundle: .main)
        return { reader.state }
    }

    static var catalogAccessState: FocusCatalogAccessState {
        (try? catalogAccess.get()()) ?? .unavailable
    }

    static var isCatalogAccessible: Bool {
        catalogAccessState == .accessible
    }

    private static let repository = FocusIntentResource<any FocusFilterRepository> {
        FocusFilterStore(location: try resolveLocation(), onReadFailure: logReadFailure)
    }

    static func store() throws -> any FocusFilterRepository {
        try repository.get()
    }

    private static let pickerCatalog = FocusIntentResource<FocusPickerCatalogReader> {
        FocusPickerCatalogReader(persistence: FocusFilterFilePersistence(directory: try resolveLocation().directory))
    }

    static func loadCatalog() -> FocusFilterCatalog {
        currentPickerCatalog()?.catalog ?? FocusFilterCatalog()
    }

    static func isChatVisible(_ id: String) -> Bool {
        guard let identifier = FocusChatIdentifier(rawValue: id) else { return false }
        return currentPickerCatalog()?.chatIds.contains(identifier) == true
    }

    private static func currentPickerCatalog() -> FocusPickerCatalogReader.Snapshot? {
        guard isCatalogAccessible else { return nil }
        do {
            let snapshot = try pickerCatalog.get().read()
            return isCatalogAccessible ? snapshot : nil
        } catch {
            logReadFailure(error)
            return nil
        }
    }

    private static func logReadFailure(_ error: Error) {
        NSLog("Telegram Focus catalog unavailable: %@", error.localizedDescription)
    }
}

final class FocusPickerCatalogReader {
    struct Snapshot {
        let catalog: FocusFilterCatalog
        let chatIds: Set<FocusChatIdentifier>
    }

    private let lock = NSLock()
    private let persistence: FocusFilterFilePersistence
    private var cached: (file: FileHandle, identity: stat, snapshot: Snapshot)?

    init(persistence: FocusFilterFilePersistence) {
        self.persistence = persistence
    }

    func read() throws -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let url = persistence.catalogURL
        if let cached, isCurrent(cached.identity, at: url) { return cached.snapshot }
        cached = nil
        let file = try FileHandle(forReadingFrom: url)
        var identity = stat()
        guard fstat(file.fileDescriptor, &identity) == 0 else { throw FocusStorageError.verificationUnavailable }
        let catalog = try persistence.loadCatalog()
        let snapshot = Snapshot(catalog: catalog, chatIds: Set(catalog.chats.map(\.id)))
        guard isCurrent(identity, at: url) else { throw FocusStorageError.verificationUnavailable }
        cached = (file, identity, snapshot)
        return snapshot
    }

    private func isCurrent(_ identity: stat, at url: URL) -> Bool {
        var current = stat()
        guard stat(url.path, &current) == 0, current.st_dev == identity.st_dev, current.st_ino == identity.st_ino else { return false }
        #if canImport(Darwin)
        let change = current.st_ctimespec, previous = identity.st_ctimespec
        #else
        let change = current.st_ctim, previous = identity.st_ctim
        #endif
        return change.tv_sec == previous.tv_sec && change.tv_nsec == previous.tv_nsec
    }
}

enum FocusStorageError: LocalizedError {
    case unavailable
    case locked
    case verificationUnavailable

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return String(localized: "Open Telegram once to prepare its Focus filters. The app and extension must share the same App Group.")
        case .verificationUnavailable:
            return String(localized: "Telegram could not verify access to its Focus catalog. Try again while Telegram is open. Saved Focus rules keep working.")
        case .locked:
            return String(localized: "Open and unlock Telegram to choose accounts, folders, and chats. Saved Focus rules keep working.")
        }
    }
}

final class FocusIntentResource<Value> {
    private let lock = NSLock()
    private let create: () throws -> Value
    private var cached: Value?

    init(_ create: @escaping () throws -> Value) {
        self.create = create
    }

    func get() throws -> Value {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let value = try create()
        cached = value
        return value
    }
}
