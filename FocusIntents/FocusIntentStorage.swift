import FocusFilterCore
import FocusFilterInfrastructure
import Foundation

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

    static func loadCatalog() -> FocusFilterCatalog {
        guard isCatalogAccessible else { return FocusFilterCatalog() }
        do {
            let repository = try store()
            repository.reload()
            let catalog = repository.policy.catalog
            return isCatalogAccessible ? catalog : FocusFilterCatalog()
        } catch {
            logReadFailure(error)
            return FocusFilterCatalog()
        }
    }

    private static func logReadFailure(_ error: Error) {
        NSLog("Telegram Focus catalog unavailable: %@", error.localizedDescription)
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
