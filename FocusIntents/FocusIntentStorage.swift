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
        let state = (try? catalogAccess.get()()) ?? .unavailable
        if state != .accessible {
            pickerCatalog.discard()
        }
        return state
    }

    static var isCatalogAccessible: Bool {
        catalogAccessState == .accessible
    }

    private static let configurationWriter = FocusIntentResource<FocusIntentConfigurationWriter> {
        let location = try resolveLocation()
        return FocusIntentConfigurationWriter(
            save: FocusFilterFilePersistence(directory: location.directory).saveConfiguration,
            postChange: DistributedFocusFilterChanges(name: location.notificationName).postChange
        )
    }

    static func saveConfiguration(_ configuration: FocusFilterConfiguration) throws {
        try configurationWriter.get().write(configuration)
    }

    private static let pickerCatalog = FocusIntentResource<FocusPickerCatalogReader> {
        let location = try resolveLocation()
        let reader = FocusPickerCatalogReader(persistence: FocusFilterFilePersistence(directory: location.directory))
        #if canImport(Darwin)
        reader.observeRevocations(location.catalogRevocations.observe)
        #endif
        return reader
    }

    static func loadCatalog() -> FocusFilterCatalog {
        withPickerCatalog { $0.catalog } ?? FocusFilterCatalog()
    }

    static func withPickerCatalog<Result>(_ project: (FocusCatalogIndex) -> Result) -> Result? {
        guard isCatalogAccessible else { return nil }
        do {
            let reader = try pickerCatalog.get()
            let snapshot = try reader.read()
            let result = project(snapshot)
            guard reader.isCurrent(snapshot), isCatalogAccessible else { return nil }
            return result
        } catch {
            logReadFailure(error)
            return nil
        }
    }

    private static func logReadFailure(_ error: Error) {
        NSLog("Telegram Focus catalog unavailable: %@", error.localizedDescription)
    }
}

final class FocusIntentConfigurationWriter {
    private let lock = NSLock()
    private let save: (FocusFilterConfiguration) throws -> Void
    private let postChange: () -> Void

    init(save: @escaping (FocusFilterConfiguration) throws -> Void, postChange: @escaping () -> Void) {
        self.save = save
        self.postChange = postChange
    }

    func write(_ configuration: FocusFilterConfiguration) throws {
        try lock.withLock { try save(configuration) }
        postChange()
    }
}

final class FocusPickerCatalogReader {
    private let lock = NSLock()
    private let persistence: FocusFilterFilePersistence
    private var cached: (file: FileHandle, identity: stat, snapshot: FocusCatalogIndex)?

    init(persistence: FocusFilterFilePersistence) {
        self.persistence = persistence
    }

    private var observation: (any FocusFilterObservation)?

    func observeRevocations(_ observe: (@escaping () -> Void) -> any FocusFilterObservation) {
        observation = observe { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.cached = nil }
        }
    }

    func isCurrent(_ snapshot: FocusCatalogIndex) -> Bool {
        lock.withLock {
            guard let cached, cached.snapshot === snapshot else { return false }
            return isCurrent(cached.identity, at: persistence.catalogURL)
        }
    }

    func read() throws -> FocusCatalogIndex {
        lock.lock()
        defer { lock.unlock() }
        let url = persistence.catalogURL
        if let cached, isCurrent(cached.identity, at: url) { return cached.snapshot }
        cached = nil
        let file = try FileHandle(forReadingFrom: url)
        var identity = stat()
        guard fstat(file.fileDescriptor, &identity) == 0 else { throw FocusStorageError.verificationUnavailable }
        let catalog = try persistence.loadCatalog()
        let snapshot = FocusCatalogIndex(catalog)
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

    func discard() {
        lock.withLock { cached = nil }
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
