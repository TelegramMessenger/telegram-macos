import AppIntents
import FocusFilterCore
import FocusFilterInfrastructure
import Foundation

private let catalog = FocusFilterCatalog(
    accounts: [FocusCatalogAccount(id: -71, title: "Private account", telegramUserId: 6123456789)],
    chats: [FocusCatalogChat(id: FocusChatIdentifier(accountId: -71, peerId: 42), title: "Private chat", telegramChatId: -1001234567)],
    folders: [FocusCatalogFolder(id: FocusFolderIdentifier(accountId: -71, folderId: 7), title: "Private folder", peerIds: [42])]
)

private final class CatalogProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var accessState = FocusCatalogAccessState.accessible
    private var deniedState = FocusCatalogAccessState.locked
    private var remainingChecks: Int?
    private var revokeOnRead = false
    private var currentCatalog = catalog
    private var nextCatalog: FocusFilterCatalog?
    private var readCount = 0
    private var permissionCheckCount = 0

    func reset(allowed: Bool, remainingChecks: Int? = nil, revokeOnRead: Bool = false, deniedState: FocusCatalogAccessState = .locked, currentCatalog: FocusFilterCatalog = catalog, nextCatalog: FocusFilterCatalog? = nil) {
        lock.lock()
        defer { lock.unlock() }
        self.accessState = allowed ? .accessible : deniedState
        self.deniedState = deniedState
        self.remainingChecks = remainingChecks
        self.revokeOnRead = revokeOnRead
        self.currentCatalog = currentCatalog
        self.nextCatalog = nextCatalog
        readCount = 0
        permissionCheckCount = 0
    }

    func state() -> FocusCatalogAccessState {
        lock.lock()
        defer { lock.unlock() }
        permissionCheckCount += 1
        guard accessState == .accessible else { return accessState }
        if let remainingChecks {
            guard remainingChecks > 0 else { return deniedState }
            self.remainingChecks = remainingChecks - 1
        }
        return .accessible
    }

    func read() -> FocusFilterCatalog {
        lock.lock()
        defer { lock.unlock() }
        readCount += 1
        if revokeOnRead {
            accessState = deniedState
        }
        if let nextCatalog {
            defer {
                currentCatalog = nextCatalog
                self.nextCatalog = nil
            }
            return currentCatalog
        }
        return currentCatalog
    }

    var counts: (reads: Int, checks: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (readCount, permissionCheckCount)
    }
}

enum FocusStorageError: Error {
    case locked
    case verificationUnavailable
}

enum FocusIntentStorage {
    fileprivate static let probe = CatalogProbe()

    static var catalogAccessState: FocusCatalogAccessState { probe.state() }

    static func loadCatalog() -> FocusFilterCatalog { probe.read() }

    static func withPickerCatalog<Result>(_ project: (FocusCatalogIndex) -> Result) -> Result? {
        guard catalogAccessState == .accessible else { return nil }
        let index = FocusCatalogIndex(probe.read())
        let result = project(index)
        guard catalogAccessState == .accessible, probe.read() == index.catalog else { return nil }
        return result
    }

    static func withRequest<Result>(_ body: () throws -> Result) rethrows -> Result {
        try body()
    }
}

private struct QueryCase {
    let name: String
    let id: String
    let telegramId: String
    let display: ([String]) async throws -> [String: DisplayRepresentation]
    let resolve: () async throws -> [String]
    let suggest: () async throws -> [String]
    let search: (String) async throws -> [String]

    static func queries(probe: CatalogProbe?, useDefaultAccess: Bool = false) -> [QueryCase] {
        let accounts: FocusAccountQuery
        let folders: FocusFolderQuery
        let chats: FocusChatQuery
        if let probe {
            if useDefaultAccess {
                accounts = FocusAccountQuery(catalogProvider: { probe.read() })
                folders = FocusFolderQuery(catalogProvider: { probe.read() })
                chats = FocusChatQuery(catalogProvider: { probe.read() })
            } else {
                accounts = FocusAccountQuery(catalogProvider: { probe.read() }, accessState: { probe.state() })
                folders = FocusFolderQuery(catalogProvider: { probe.read() }, accessState: { probe.state() })
                chats = FocusChatQuery(catalogProvider: { probe.read() }, accessState: { probe.state() })
            }
        } else {
            accounts = FocusAccountQuery()
            folders = FocusFolderQuery()
            chats = FocusChatQuery()
        }
        return [
            QueryCase(name: "account", id: "-71", telegramId: "6123456789",
                display: accounts.displayRepresentations(for:),
                resolve: { try await accounts.entities(for: ["-71", "-071", "invalid", "9223372036854775808"]).map(\.id) },
                suggest: { try await accounts.suggestedEntities().map(\.id) },
                search: { try await accounts.entities(matching: $0).map(\.id) }),
            QueryCase(name: "folder", id: "-71:7", telegramId: "6123456789",
                display: folders.displayRepresentations(for:),
                resolve: { try await folders.entities(for: ["-71:7", "-071:07", "invalid", "-71:2147483648"]).map(\.id) },
                suggest: { try await folders.suggestedEntities().map(\.id) },
                search: { try await folders.entities(matching: $0).map(\.id) }),
            QueryCase(name: "chat", id: "-71:42", telegramId: "-1001234567",
                display: chats.displayRepresentations(for:),
                resolve: { try await chats.entities(for: ["-71:42", "-071:042", "invalid", "-71:9223372036854775808"]).map(\.id) },
                suggest: { try await chats.suggestedEntities().map(\.id) },
                search: { try await chats.entities(matching: $0).map(\.id) })
        ]
    }
}

private struct Failure: Error, CustomStringConvertible {
    let description: String
}

private func expect(_ condition: Bool, _ message: String) throws {
    guard condition else { throw Failure(description: message) }
}

private func expectLocked(_ operation: () async throws -> [String], _ context: String) async throws {
    do {
        _ = try await operation()
        throw Failure(description: "\(context): expected locked error")
    } catch FocusStorageError.locked {
    }
}

private func expectSavedID(_ values: [String], _ query: QueryCase) throws {
    try expect(values == [query.id], "\(query.name): saved ID preserved, invalid IDs filtered and normalized duplicates removed")
}

private func expectDenied(_ operation: () async throws -> [String], state: FocusCatalogAccessState, context: String) async throws {
    do {
        _ = try await operation()
        throw Failure(description: "\(context): expected denied error")
    } catch FocusStorageError.locked {
        try expect(state == .locked, "\(context): verification failure must not report locked")
    } catch FocusStorageError.verificationUnavailable {
        try expect(state == .unavailable, "\(context): lock must not report verification failure")
    }
}

private func testDeniedQueries() async throws {
    let probe = CatalogProbe()
    for state in [FocusCatalogAccessState.locked, .unavailable] {
        probe.reset(allowed: false, deniedState: state)
        for query in QueryCase.queries(probe: probe) {
            try expectSavedID(try await query.resolve(), query)
            try await expectDenied(query.suggest, state: state, context: "\(query.name) suggestions")
            for search in ["Private", query.telegramId, "", " \n\t"] {
                try await expectDenied({ try await query.search(search) }, state: state, context: "\(query.name) search \(search)")
            }
        }
        try expect(probe.counts.reads == 0, "denied query routes never read the catalog")
    }
}

private func testAllowedQueries() async throws {
    let probe = CatalogProbe()
    probe.reset(allowed: true)
    FocusIntentStorage.probe.reset(allowed: true)
    for query in QueryCase.queries(probe: probe) {
        probe.reset(allowed: true)
        let resolved = try await query.resolve()
        try expectSavedID(resolved, query)
        try expect(probe.counts.reads == 0, "ID lookup never loads private metadata")
        try expect(try await query.suggest() == resolved, "\(query.name) suggestions")
        for search in ["private", query.telegramId, "", " \n\t"] {
            try expect(try await query.search(search) == resolved, "\(query.name) matching \(search)")
        }
        try expect(try await query.search("no matching entity").isEmpty, "\(query.name) nonmatching search")
        if query.name != "account" {
            try expect(try await query.search("Private account") == resolved, "\(query.name) search by account title")
        }
    }
    try expect(FocusIntentStorage.probe.counts.checks == 0, "projection must not perform live display permission checks per row")
}

private func testRevokedQueries() async throws {
    let probe = CatalogProbe()
    for state in [FocusCatalogAccessState.locked, .unavailable] {
        for revokeDuringRead in [true, false] {
            for query in QueryCase.queries(probe: probe) {
                func allowUntilRevocation() {
                    probe.reset(allowed: true, remainingChecks: revokeDuringRead ? nil : 2, revokeOnRead: revokeDuringRead, deniedState: state)
                }
                allowUntilRevocation()
                try expectSavedID(try await query.resolve(), query)
                try expect(probe.counts.reads == 0, "\(query.name) ID lookup does not depend on access")
                allowUntilRevocation()
                try await expectDenied(query.suggest, state: state, context: "\(query.name) suggestions revoked")
                try expect(probe.counts.reads == 1, "\(query.name) suggestions read before revocation")
                for search in ["Private", ""] {
                    allowUntilRevocation()
                    try await expectDenied({ try await query.search(search) }, state: state, context: "\(query.name) search revoked")
                    try expect(probe.counts.reads == 1, "\(query.name) search reads before revocation")
                }
                probe.reset(allowed: true)
                let recovered = try await query.suggest()
                try expect(recovered == [query.id], "\(query.name) restores after access recovers")
            }
        }
    }
}

private func testDefaultAccessWiring() async throws {
    let provider = CatalogProbe()
    for queries in [QueryCase.queries(probe: nil), QueryCase.queries(probe: provider, useDefaultAccess: true)] {
        FocusIntentStorage.probe.reset(allowed: false)
        provider.reset(allowed: true)
        for query in queries {
            try expectSavedID(try await query.resolve(), query)
            try await expectLocked(query.suggest, "default \(query.name) suggestions")
            try await expectLocked({ try await query.search("") }, "default \(query.name) blank search")
        }
        try expect(FocusIntentStorage.probe.counts.reads == 0, "default storage not read while locked")
        try expect(provider.counts.reads == 0, "injected catalog with default access not read while locked")
        FocusIntentStorage.probe.reset(allowed: true)
        for query in queries {
            let recovered = try await query.suggest()
            try expect(recovered == [query.id], "default \(query.name) unlock restores catalog")
        }
    }
}

private func testExistingDisplayRedaction() async throws {
    FocusIntentStorage.probe.reset(allowed: true)
    let account = try await FocusAccountQuery().suggestedEntities()[0]
    let folder = try await FocusFolderQuery().suggestedEntities()[0]
    let chat = try await FocusChatQuery().suggestedEntities()[0]
    let accountHash = account.hashValue
    let folderHash = folder.hashValue
    let chatHash = chat.hashValue
    try expect(account.displayRepresentation.title == "Private account (6123456789)", "unlocked account display")
    try expect(folder.displayRepresentation.subtitle == "Private account (6123456789)", "unlocked folder subtitle")
    try expect(chat.displayRepresentation.title == "Private chat (-1001234567)", "unlocked chat display")
    FocusIntentStorage.probe.reset(allowed: true, currentCatalog: .init(accounts: catalog.accounts))
    try expect(chat.displayRepresentation.title == "Unavailable chat" && chat.displayRepresentation.subtitle == nil, "existing entity redacts a newly hidden peer")
    let hiddenChat = try await FocusChatQuery().entities(for: [chat.id])[0]
    try expect(hiddenChat.id == chat.id && hiddenChat.displayRepresentation.subtitle == nil, "saved hidden chat retains only its rule identity on display")
    try expect(try await FocusChatQuery().suggestedEntities().isEmpty, "hidden chat excluded from suggestions")
    try expect(try await FocusChatQuery().entities(matching: "-1001234567").isEmpty, "hidden chat excluded from numeric search")
    FocusIntentStorage.probe.reset(allowed: false)
    let displays = [account.displayRepresentation, folder.displayRepresentation, chat.displayRepresentation]
    for (display, expected) in zip(displays, ["Locked account", "Locked folder", "Locked chat"]) {
        try expect(display.title == expected && display.subtitle == nil, "existing entity redacts titles, public IDs and subtitle on lock")
    }
    let restoredAccount = try await FocusAccountQuery().entities(for: [account.id])[0]
    let restoredFolder = try await FocusFolderQuery().entities(for: [folder.id])[0]
    let restoredChat = try await FocusChatQuery().entities(for: [chat.id])[0]
    try expect(account == restoredAccount && accountHash == restoredAccount.hashValue, "account identity stable when locked")
    try expect(folder == restoredFolder && folderHash == restoredFolder.hashValue, "folder identity stable when locked")
    try expect(chat == restoredChat && chatHash == restoredChat.hashValue, "chat identity stable when locked")
    try expect(FocusIntentStorage.probe.counts.reads == 0, "display redaction and saved IDs do not read catalog")
    FocusIntentStorage.probe.reset(allowed: false, deniedState: .unavailable)
    for (display, expected) in zip([account.displayRepresentation, folder.displayRepresentation, chat.displayRepresentation], ["Unavailable account", "Unavailable folder", "Unavailable chat"]) {
        try expect(display.title == expected && display.subtitle == nil, "existing entities distinguish unavailable verification without disclosing names")
    }
    for query in QueryCase.queries(probe: nil) {
        try expectSavedID(try await query.resolve(), query)
        try await expectDenied(query.suggest, state: .unavailable, context: "default unavailable suggestions")
        try await expectDenied({ try await query.search("") }, state: .unavailable, context: "default unavailable search")
    }
    FocusIntentStorage.probe.reset(allowed: true)
    try expect(account.displayRepresentation.title == "Private account (6123456789)", "existing account display restores after unlock")
    try expect(folder.displayRepresentation.title == "Private folder", "existing folder display restores after unlock")
    try expect(chat.displayRepresentation.subtitle == "Private account (6123456789)", "existing chat subtitle restores after unlock")
    try expect(restoredAccount.displayRepresentation.title == "Private account (6123456789)", "account restored while locked resolves after unlock")
    try expect(restoredFolder.displayRepresentation.title == "Private folder", "folder restored while locked resolves after unlock")
    try expect(restoredChat.displayRepresentation.title == "Private chat (-1001234567)", "chat restored while locked resolves after unlock")
    let renamed = FocusFilterCatalog(
        accounts: [.init(id: -71, title: "Renamed account")],
        chats: [.init(id: catalog.chats[0].id, title: "Renamed chat")],
        folders: [.init(id: catalog.folders[0].id, title: "Renamed folder", peerIds: [42])]
    )
    FocusIntentStorage.probe.reset(allowed: true, currentCatalog: renamed)
    try expect(account.displayRepresentation.title == "Renamed account", "account drops stale title and Telegram ID")
    try expect(folder.displayRepresentation.title == "Renamed folder", "folder title updates")
    try expect(chat.displayRepresentation.title == "Renamed chat" && chat.displayRepresentation.subtitle == "Renamed account", "chat updates both labels")
    FocusIntentStorage.probe.reset(allowed: true, currentCatalog: .init())
    for (display, expected) in zip([account.displayRepresentation, folder.displayRepresentation, chat.displayRepresentation], ["Unavailable account", "Unavailable folder", "Unavailable chat"]) {
        try expect(display.title == expected && display.subtitle == nil, "removed entries do not retain metadata")
    }
}

private func testSavedDisplays() async throws {
    let probe = FocusIntentStorage.probe
    for query in QueryCase.queries(probe: nil) {
        let ids = [query.id, query.id, "0", "0:0"]
        for state in [FocusCatalogAccessState.locked, .unavailable] {
            let expected = (state == .locked ? "Locked " : "Unavailable ") + query.name
            probe.reset(allowed: false, deniedState: state)
            let denied = try await query.display(ids)
            try expect(denied[query.id]?.title == expected && denied.values.allSatisfy { $0.subtitle == nil }, "batch redacts saved entries")
            try expect(probe.counts.reads == 0, "denied batch skips catalog")
            for revokeOnRead in [true, false] {
                probe.reset(allowed: true, remainingChecks: revokeOnRead ? nil : 1, revokeOnRead: revokeOnRead, deniedState: state)
                let revoked = try await query.display(ids)
                try expect(revoked.count == 3 && revoked.values.allSatisfy { $0.title == expected && $0.subtitle == nil }, "mid-request revocation redacts every row")
            }
        }
        probe.reset(allowed: true)
        let visible = try await query.display(ids)
        try expect(visible[query.id]?.title.hasPrefix("Private \(query.name)") == true, "saved display restored from fresh catalog")
        try expect(visible["0"]?.title == "Unavailable \(query.name)" && visible["0:0"]?.subtitle == nil, "unknown entries use neutral labels")
        try expect(probe.counts.reads <= 2, "batch loads catalog independently of row count")
        probe.reset(allowed: true, nextCatalog: .init())
        let replaced = try await query.display(ids)
        try expect(replaced.values.allSatisfy { $0.title == "Unavailable \(query.name)" && $0.subtitle == nil }, "catalog replacement redacts pending batch")
    }
}

private func testVisibilityChangesDuringProjection() async throws {
    let query = FocusChatQuery()
    let probe = FocusIntentStorage.probe
    probe.reset(allowed: true, nextCatalog: .init())
    let resolved = try await query.entities(for: ["-71:42"])
    try expect(resolved.count == 1 && resolved[0].id == "-71:42" && resolved[0].displayRepresentation.title == "Unavailable chat", "stale query preserves the saved ID and redacts its label")
    let chat = QueryCase.queries(probe: nil)[2]
    for operation in [chat.suggest, { try await chat.search("Private chat") }] {
        probe.reset(allowed: true, nextCatalog: .init())
        try await expectDenied(operation, state: .unavailable, context: "hidden membership changed during query")
    }
}

@main
private enum FocusCatalogQueryTests {
    static func main() async throws {
        try await testDeniedQueries()
        try await testAllowedQueries()
        try await testRevokedQueries()
        try await testDefaultAccessWiring()
        try await testExistingDisplayRedaction()
        try await testSavedDisplays()
        try await testVisibilityChangesDuringProjection()
        print("PASS: production catalog queries, search, revocation, live display redaction and stable saved IDs (AppIntents fixture)")
    }
}
