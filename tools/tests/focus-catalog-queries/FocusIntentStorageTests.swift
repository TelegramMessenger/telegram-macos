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
    var notificationName: String { "test" }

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

struct DistributedFocusFilterChanges {
    init(name: String) {}
    func postChange() { preconditionFailure("Unexpected distributed notification") }
}

#endif

private final class CatalogRevocation: FocusFilterObservation {
    private var revoke: (() -> Void)?

    func observe(_ revoke: @escaping () -> Void) -> any FocusFilterObservation {
        self.revoke = revoke
        return self
    }

    func post() {
        revoke?()
    }

    func invalidate() {
        revoke = nil
    }
}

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
        let revocations = CatalogRevocation()
        reader.observeRevocations(revocations.observe)
        weak var cached: FocusCatalogIndex?
        do {
            let visible = try reader.read()
            precondition(visible.catalog == original && visible.chat(chat.id) == chat)
            precondition(reader.isCurrent(visible))
            cached = visible
        }
        precondition(cached != nil)
        revocations.post()
        precondition(cached == nil)
        let beforeLock = try reader.read()
        revocations.post()
        precondition(!reader.isCurrent(beforeLock))
        let afterUnlock = try reader.read()
        precondition(reader.isCurrent(afterUnlock) && !reader.isCurrent(beforeLock))
        try persistence.saveCatalog(FocusFilterCatalog())
        precondition(!reader.isCurrent(afterUnlock))
        let hidden = try reader.read()
        precondition(hidden.chat(chat.id) == nil && hidden.catalog.chats.isEmpty)
        try persistence.saveCatalog(original)
        let restored = try reader.read()
        precondition(restored.chat(chat.id) == chat)
        try Data("corrupt".utf8).write(to: persistence.catalogURL, options: .atomic)
        precondition((try? reader.read()) == nil)
        try FileManager.default.removeItem(at: persistence.catalogURL)
        precondition((try? reader.read()) == nil)
        try persistence.saveCatalog(original)
        let recovered = try reader.read()
        precondition(recovered.catalog == original)
    }

    static func testConfigurationWriter() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let persistence = FocusFilterFilePersistence(directory: directory)
        var delivered: [FocusFilterConfiguration] = []
        var attempts = 0
        let writer = FocusIntentResource<FocusIntentConfigurationWriter> {
            attempts += 1
            if attempts == 1 { throw FocusStorageError.unavailable }
            return FocusIntentConfigurationWriter(save: persistence.saveConfiguration) {
                guard let saved = try? persistence.loadConfiguration() else {
                    preconditionFailure("Change posted before the rule was saved")
                }
                delivered.append(saved)
            }
        }
        precondition((try? writer.get()) == nil)
        let first = try writer.get()
        let second = try writer.get()
        precondition(first === second && attempts == 2)
        let configuration = FocusFilterConfiguration(
            accountIds: [71],
            chatIds: [.init(accountId: 71, peerId: 21)],
            folderIds: [.init(accountId: 71, folderId: 4)],
            effect: .both
        )
        try first.write(configuration)
        precondition(delivered == [configuration])
        precondition(!FileManager.default.fileExists(atPath: persistence.catalogURL.path))
        let marker = directory.appendingPathComponent("configuration.saved")
        try FileManager.default.removeItem(at: marker)
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        do {
            try second.write(FocusFilterConfiguration())
            preconditionFailure("A failed write must propagate to the intent")
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            precondition(delivered == [configuration])
        }
        try FileManager.default.removeItem(at: marker)
        let retained = try persistence.loadConfiguration()
        precondition(retained == configuration)
        try Data("unreadable".utf8).write(to: persistence.catalogURL)
        try second.write(FocusFilterConfiguration())
        precondition(delivered == [configuration, FocusFilterConfiguration()])
    }

    static func main() throws {
        try testPickerCatalogReplacement()
        try testConfigurationWriter()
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
        print("PASS: revocation releases the cached index and invalidates outstanding snapshots even across unlock")
        print("PASS: write-only rule storage retries initialization and posts changes only after successful saves without a usable catalog")
        print("PASS: production admission cache retries failed initialization, serializes concurrent requests and observes live lock/error recovery")
    }
}
