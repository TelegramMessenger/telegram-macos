import FocusFilterCore
import FocusFilterInfrastructure
import Foundation

#if os(Linux)
extension String {
    init(localized value: String) {
        self = value
    }
}

struct FocusFilterStorageLocation {
    var directory: URL { URL(fileURLWithPath: "/unavailable") }
    var catalogAccessDirectory: URL { directory }

    static func resolve(appGroupIdentifier: String, buildSource: String?) throws -> Self {
        throw FocusCatalogAccessError.unavailable
    }
}

struct FocusExtensionLifecycle {
    struct Request {
        func invalidate() {}
    }

    static func start() -> Self? { nil }
    func beginRequest() -> Request? { nil }
}

extension FocusCatalogAccessReader {
    convenience init(storageDirectory: URL, extensionBundle: Bundle) throws {
        throw FocusCatalogAccessError.unavailable
    }
}

final class FocusFilterStore: FocusFilterRepository {
    var policy = FocusFilterPolicy()

    init(location: FocusFilterStorageLocation, onReadFailure: @escaping (Error) -> Void) {}
    func reload() {}
    func updateConfiguration(_ configuration: FocusFilterConfiguration) throws {}
    func updateCatalog(_ catalog: FocusFilterCatalog) throws {}
    func observe(_ observer: @escaping (FocusFilterPolicy) -> Void) -> any FocusFilterObservation {
        fatalError("Unexpected repository observation")
    }
}

#endif

private final class Probe: @unchecked Sendable {
    private let lock = NSLock()
    private var attempts = 0
    private var reads = 0
    private var failures = 2
    private var result = FocusCatalogAccessState.accessible

    func makeReader() throws -> () -> FocusCatalogAccessState {
        lock.lock()
        defer { lock.unlock() }
        attempts += 1
        if failures > 0 {
            failures -= 1
            throw FocusCatalogAccessError.unavailable
        }
        return { self.read() }
    }

    func setState(_ state: FocusCatalogAccessState) {
        lock.lock()
        defer { lock.unlock() }
        result = state
    }

    func read() -> FocusCatalogAccessState {
        lock.lock()
        defer { lock.unlock() }
        reads += 1
        return result
    }

    var counts: (attempts: Int, reads: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (attempts, reads)
    }
}

@main
private enum FocusIntentStorageTests {
    static func testPickerCatalogReplacement() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let persistence = FocusFilterFilePersistence(directory: directory)
        let reader = FocusPickerCatalogReader(persistence: persistence)
        let chat = FocusCatalogChat(id: .init(accountId: 1, peerId: 2), title: "Before hiding")
        let original = FocusFilterCatalog(chats: [chat])
        precondition((try? reader.read()) == nil)
        try persistence.saveCatalog(original)
        for _ in 0..<2 {
            let visible = try reader.read()
            precondition(visible.catalog == original && visible.chatIds == [chat.id])
        }
        try persistence.saveCatalog(FocusFilterCatalog())
        let hidden = try reader.read()
        precondition(hidden.chatIds.isEmpty && hidden.catalog.chats.isEmpty)
        try persistence.saveCatalog(original)
        let restored = try reader.read()
        precondition(restored.chatIds == [chat.id])
        try Data("corrupt".utf8).write(to: persistence.catalogURL, options: .atomic)
        precondition((try? reader.read()) == nil)
        try FileManager.default.removeItem(at: persistence.catalogURL)
        precondition((try? reader.read()) == nil)
        try persistence.saveCatalog(original)
        let recovered = try reader.read()
        precondition(recovered.catalog == original)
    }

    static func main() throws {
        try testPickerCatalogReplacement()
        let probe = Probe()
        let resource = FocusIntentResource(probe.makeReader)
        func accessState() -> FocusCatalogAccessState { (try? resource.get()()) ?? .unavailable }
        precondition(accessState() == .unavailable)
        precondition(accessState() == .unavailable)
        precondition(probe.counts.reads == 0)
        precondition(accessState() == .accessible)
        precondition(probe.counts.attempts == 3)
        for state in [FocusCatalogAccessState.locked, .unavailable, .accessible] {
            probe.setState(state)
            DispatchQueue.concurrentPerform(iterations: 100) { _ in
                precondition(accessState() == state)
            }
        }
        precondition(probe.counts.attempts == 3)
        precondition(probe.counts.reads == 301)
        let concurrentProbe = Probe()
        let concurrentAccess = FocusIntentResource(concurrentProbe.makeReader)
        let resultLock = NSLock()
        var unavailable = 0
        var accessible = 0
        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            let state = (try? concurrentAccess.get()()) ?? FocusCatalogAccessState.unavailable
            resultLock.lock()
            defer { resultLock.unlock() }
            switch state {
            case .unavailable: unavailable += 1
            case .accessible: accessible += 1
            case .locked: preconditionFailure("Initialization failure must not report locked")
            }
        }
        precondition(unavailable == 2 && accessible == 98)
        precondition(concurrentProbe.counts.attempts == 3)
        precondition(concurrentProbe.counts.reads == 98)
        #if os(Linux)
        let location = FocusFilterStorageLocation()
        #else
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: container) }
        let location = FocusFilterStorageLocation(container: container, appGroupIdentifier: UUID().uuidString, buildChannel: "debug")
        #endif
        var storeAttempts = 0
        let storage = FocusIntentResource<any FocusFilterRepository> {
            storeAttempts += 1
            if storeAttempts == 1 { throw FocusStorageError.unavailable }
            return FocusFilterStore(location: location, onReadFailure: { _ in })
        }
        precondition((try? storage.get()) == nil)
        guard let first = try? storage.get(), let second = try? storage.get() else { preconditionFailure("Store recovery") }
        precondition(first === second && storeAttempts == 2)
        #if !os(Linux)
        let configuration = FocusFilterConfiguration(accountIds: [71], chatIds: [.init(accountId: 71, peerId: 21)])
        do {
            try first.updateConfiguration(configuration)
        } catch {
            preconditionFailure("Unable to save a rule after storage recovery: \(error)")
        }
        second.reload()
        precondition(second.policy.configuration == configuration)
        #endif
        print("PASS: repository retries initial failure and reuses a successful connection")
        print("PASS: production admission cache retries failed initialization, serializes concurrent requests and observes live lock/error recovery")
    }
}
