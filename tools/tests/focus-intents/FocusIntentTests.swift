import AppIntents
import FocusFilterCore
import FocusFilterInfrastructure
import Foundation

enum TestFailure: Error {
    case unexpectedStorageAccess
    case persistence
}

enum FocusStorageError: Error {
    case locked
    case verificationUnavailable
}

enum FocusIntentStorage {
    static var catalogAccessState = FocusCatalogAccessState.accessible
    static var repository: (any FocusFilterRepository)?
    static var displayCatalog = FocusFilterCatalog()
    static var displayReads = 0

    static func withRequest<Result>(_ work: () throws -> Result) rethrows -> Result {
        try work()
    }

    static func saveConfiguration(_ configuration: FocusFilterConfiguration) throws {
        guard let repository else {
            throw TestFailure.unexpectedStorageAccess
        }
        try repository.updateConfiguration(configuration)
    }

    static func loadCatalog() -> FocusFilterCatalog {
        preconditionFailure("Tests must inject a catalog provider")
    }

    static func withPickerCatalog<Result>(_ project: (FocusCatalogIndex) -> Result) -> Result? {
        guard catalogAccessState == .accessible else { return nil }
        displayReads += 1
        return project(FocusCatalogIndex(displayCatalog))
    }
}

private final class TestObservation: FocusFilterObservation {
    func invalidate() {
    }
}

private final class TestRepository: FocusFilterRepository {
    var policy = FocusFilterPolicy()
    var configurations: [FocusFilterConfiguration] = []
    var failWrites = false

    func observe(_ observer: @escaping (FocusFilterPolicy) -> Void) -> any FocusFilterObservation {
        observer(policy)
        return TestObservation()
    }

    func reload() {
    }

    func updateConfiguration(_ configuration: FocusFilterConfiguration) throws {
        if failWrites {
            throw TestFailure.persistence
        }
        configurations.append(configuration)
        policy = FocusFilterPolicy(configuration: configuration, catalog: policy.catalog)
    }

    func updateCatalog(_ catalog: FocusFilterCatalog) throws {
        policy = FocusFilterPolicy(configuration: policy.configuration, catalog: catalog)
    }
}

private final class TestCatalogSource: @unchecked Sendable {
    private let catalog: FocusFilterCatalog
    private let lock = NSLock()
    private var readCount = 0

    init(catalog: FocusFilterCatalog) {
        self.catalog = catalog
    }

    var reads: Int {
        lock.lock()
        defer { lock.unlock() }
        return readCount
    }

    func loadCatalog() -> FocusFilterCatalog {
        lock.lock()
        defer { lock.unlock() }
        readCount += 1
        return catalog
    }
}

private final class TestCatalogPermission: @unchecked Sendable {
    private let lock = NSLock()
    private var available = true
    private var remainingChecks: Int?

    func allow(_ available: Bool, checks: Int? = nil) {
        lock.lock()
        defer { lock.unlock() }
        self.available = available
        remainingChecks = checks
    }

    func isAllowed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard available else { return false }
        if let remainingChecks {
            guard remainingChecks > 0 else { return false }
            self.remainingChecks = remainingChecks - 1
        }
        return true
    }
}

@main
private enum FocusIntentTests {
    private static func testFolderAccountIdentifiers() async throws {
        let catalog = FocusFilterCatalog(
            accounts: [
                .init(id: -71, title: "Account", telegramUserId: 6_123_456_789),
                .init(id: 72, title: "Account", telegramUserId: 7_123_456_789),
                .init(id: 73, title: "Legacy")
            ],
            folders: [
                .init(id: .init(accountId: -71, folderId: -1), title: "All Chats", peerIds: []),
                .init(id: .init(accountId: -71, folderId: 7), title: "Work", peerIds: []),
                .init(id: .init(accountId: 72, folderId: 7), title: "Work", peerIds: []),
                .init(id: .init(accountId: 73, folderId: 7), title: "Work", peerIds: [])
            ]
        )
        FocusIntentStorage.displayCatalog = catalog
        let query = FocusFolderQuery(catalogProvider: { catalog })
        let suggested = try await query.suggestedEntities()
        let restored = try await query.entities(for: suggested.map(\.id))
        let expected = ["All Chats", "Work", "Work", "Work"]
        let expectedAccounts = ["Account (6123456789)", "Account (6123456789)", "Account (7123456789)", "Legacy"]
        precondition(suggested.map { String(localized: $0.displayRepresentation.title) } == expected)
        precondition(restored.map { String(localized: $0.displayRepresentation.title) } == expected)
        precondition(suggested.map { String(localized: $0.displayRepresentation.subtitle!) } == expectedAccounts)
        precondition(restored.map { String(localized: $0.displayRepresentation.subtitle!) } == expectedAccounts)
        let matchingAccount = try await query.entities(matching: "6123456789")
        let matchingFolder = try await query.entities(matching: "Work")
        let matchingInternal = try await query.entities(matching: "-71:7")
        precondition(matchingAccount.map(\.id) == ["-71:-1", "-71:7"])
        precondition(matchingFolder.map(\.id) == ["-71:7", "72:7", "73:7"])
        precondition(matchingInternal.isEmpty)
        let unavailable = try await query.entities(for: ["-71:99", "74:7"])
        precondition(String(localized: unavailable[0].displayRepresentation.title) == String(localized: "Unavailable folder"))
        precondition(unavailable.allSatisfy { $0.displayRepresentation.subtitle == nil })
        precondition(String(localized: unavailable[1].displayRepresentation.title) == String(localized: "Unavailable folder"))
        let intent = TelegramFocusFilter()
        intent.folders = Set(restored)
        precondition(intent.configuration.folderIds == Set(catalog.folders.map(\.id)))
        precondition(!intent.folders!.insert(FocusFolderEntity(id: "-71:7")).inserted)
    }

    private static func testTelegramChatIdentifiers() async throws {
        let catalog = FocusFilterCatalog(
            accounts: [.init(id: -71, title: "Account", telegramUserId: 6_123_456_789)],
            chats: [
                .init(id: .init(accountId: -71, peerId: 42), title: "User", telegramChatId: 42),
                .init(id: .init(accountId: -71, peerId: 4_294_967_338), title: "Group", telegramChatId: -42),
                .init(id: .init(accountId: -71, peerId: 8_589_934_634), title: "Channel", telegramChatId: -1_000_000_000_042),
                .init(id: .init(accountId: -71, peerId: 12_884_901_930), title: "Secret", telegramChatId: -1_999_999_999_958),
                .init(id: .init(accountId: -71, peerId: 99), title: "Legacy")
            ],
            folders: [.init(id: .init(accountId: -71, folderId: 7), title: "Folder", peerIds: [])]
        )
        FocusIntentStorage.displayCatalog = catalog
        let query = FocusChatQuery(catalogProvider: { catalog })
        let suggested = try await query.suggestedEntities()
        let restored = try await query.entities(for: suggested.map(\.id))
        let expected = ["User (42)", "Group (-42)", "Channel (-1000000000042)", "Secret (-1999999999958)", "Legacy"]
        precondition(suggested.map { String(localized: $0.displayRepresentation.title) } == expected)
        precondition(restored.map { String(localized: $0.displayRepresentation.title) } == expected)
        precondition(restored.allSatisfy { String(localized: $0.displayRepresentation.subtitle!) == "Account (6123456789)" })
        let foundByTelegramId = try await query.entities(matching: "-1000000000042")
        let foundByInternalId = try await query.entities(matching: "-71:8589934634")
        precondition(foundByTelegramId.map(\.id) == ["-71:8589934634"])
        precondition(foundByInternalId.isEmpty)
        let intent = TelegramFocusFilter()
        intent.chats = Set(restored)
        precondition(intent.configuration.chatIds == Set(catalog.chats.map(\.id)))
        let folders = try await FocusFolderQuery(catalogProvider: { catalog }).suggestedEntities()
        precondition(String(localized: folders[0].displayRepresentation.subtitle!) == "Account (6123456789)")
    }

    private static func testTelegramAccountIdentifiers() async throws {
        let localId: Int64 = -8_000_000_000_000_000_001
        let telegramId: Int64 = 6_123_456_789
        let catalog = try JSONDecoder().decode(FocusFilterCatalog.self, from: Data(#"{"accounts":[{"id":-8000000000000000001,"title":"Same","telegramUserId":6123456789},{"id":8000000000000000001,"title":"Same","telegramUserId":7123456789}],"chats":[],"folders":[]}"#.utf8))
        FocusIntentStorage.displayCatalog = catalog
        let query = FocusAccountQuery(catalogProvider: { catalog })
        let restored = try await query.entities(for: [String(localId)])
        let suggested = try await query.suggestedEntities()
        precondition(restored.count == 1 && restored[0].id == String(localId))
        precondition(String(localized: restored[0].displayRepresentation.title) == "Same (6123456789)", "Account labels must show the Telegram user ID, not the local account record ID")
        precondition(suggested.map { String(localized: $0.displayRepresentation.title) } == ["Same (6123456789)", "Same (7123456789)"])
        let foundByTelegramId = try await query.entities(matching: String(telegramId))
        let foundByLocalId = try await query.entities(matching: String(localId))
        precondition(foundByTelegramId.map(\.id) == [String(localId)])
        precondition(foundByLocalId.isEmpty)
        let intent = TelegramFocusFilter()
        intent.accounts = Set(restored)
        precondition(intent.configuration.accountIds == [localId])
        let reads = FocusIntentStorage.displayReads
        precondition(String(localized: intent.displayRepresentation.title) == String(localized: "Filter Telegram"))
        precondition(String(localized: intent.displayRepresentation.subtitle!) == String(localized: "Allow Selected"))
        precondition(FocusIntentStorage.displayReads == reads)
        let policy = FocusFilterPolicy(configuration: intent.configuration, catalog: catalog)
        precondition(!policy.includes(accountId: localId, peerId: 42, effect: .notifications))
        precondition(policy.includes(accountId: telegramId, peerId: 42, effect: .notifications))
    }

    private static func testLegacyAccountIdentifiers() async throws {
        let legacy = try JSONDecoder().decode(FocusFilterCatalog.self, from: Data(#"{"accounts":[{"id":-123,"title":"Same"},{"id":456,"title":"Same"}],"chats":[],"folders":[]}"#.utf8))
        FocusIntentStorage.displayCatalog = legacy
        let query = FocusAccountQuery(catalogProvider: { legacy })
        let suggested = try await query.suggestedEntities()
        precondition(suggested.map { String(localized: $0.displayRepresentation.title) } == ["Same", "Same"])
        let restored = try await query.entities(for: ["-123", "456", "-789"])
        precondition(restored.map(\.id) == ["-123", "456", "-789"])
        precondition(String(localized: restored[2].displayRepresentation.title) == String(localized: "Unavailable account"))
        precondition(!String(localized: restored[2].displayRepresentation.title).contains("Telegram ID"))
        let refreshed = FocusAccountEntity(id: "-123")
        precondition(Set([suggested[0], refreshed]).count == 1)
        let intent = TelegramFocusFilter()
        intent.accounts = Set(restored)
        precondition(intent.configuration.accountIds == [-123, 456, -789])
    }

    private static func testUniqueSelections() async throws {
        FocusIntentStorage.displayCatalog = FocusFilterCatalog(
            accounts: [.init(id: 1, title: "Same", telegramUserId: 101), .init(id: 2, title: "Same", telegramUserId: 202)],
            chats: [
                .init(id: .init(accountId: 1, peerId: 42), title: "Same", telegramChatId: 42),
                .init(id: .init(accountId: 1, peerId: 43), title: "Same", telegramChatId: 43),
                .init(id: .init(accountId: 2, peerId: 42), title: "Same", telegramChatId: 42),
                .init(id: .init(accountId: 1, peerId: 4_294_967_338), title: "Same", telegramChatId: -42)
            ],
            folders: [
                .init(id: .init(accountId: 1, folderId: 7), title: "Same", peerIds: []),
                .init(id: .init(accountId: 1, folderId: 8), title: "Same", peerIds: []),
                .init(id: .init(accountId: 2, folderId: 7), title: "Same", peerIds: [])
            ]
        )
        let account = FocusAccountEntity(id: "1")
        let otherAccount = FocusAccountEntity(id: "2")
        let folder = FocusFolderEntity(id: "1:7")
        let otherFolder = FocusFolderEntity(id: "1:8")
        let crossAccountFolder = FocusFolderEntity(id: "2:7")
        let chat = FocusChatEntity(id: "1:42")
        let otherChat = FocusChatEntity(id: "1:43")
        let crossAccountChat = FocusChatEntity(id: "2:42")
        let secretChat = FocusChatEntity(id: "1:4294967338")
        let intent = TelegramFocusFilter()
        intent.accounts = [account, account, otherAccount]
        intent.folders = [folder, folder, otherFolder, crossAccountFolder]
        intent.chats = [chat, chat, otherChat, crossAccountChat, secretChat]
        precondition(intent.accounts?.count == 2, "Account selection must be unique by ID")
        precondition(intent.folders?.count == 3, "Folder selection must be unique by account and folder ID")
        precondition(intent.chats?.count == 4, "Chat selection must preserve different accounts and peer namespaces")
        intent.accounts?.remove(FocusAccountEntity(id: "1"))
        intent.folders?.remove(FocusFolderEntity(id: "1:7"))
        intent.chats?.remove(FocusChatEntity(id: "1:42"))
        precondition(intent.accounts?.count == 1)
        precondition(intent.folders?.count == 2)
        precondition(intent.chats?.count == 3)
        intent.accounts?.insert(account)
        intent.folders?.insert(folder)
        intent.chats?.insert(chat)
        precondition(intent.configuration.accountIds == [1, 2])
        precondition(intent.configuration.folderIds.count == 3)
        precondition(intent.configuration.chatIds.count == 4)
        precondition(String(localized: account.displayRepresentation.title) == "Same (101)")
        precondition(String(localized: folder.displayRepresentation.title) == "Same")
        precondition(String(localized: chat.displayRepresentation.title) == "Same (42)")
        precondition(Set([account, otherAccount].map { String(localized: $0.displayRepresentation.title) }).count == 2)
        precondition(Set([folder, otherFolder, crossAccountFolder].map { String(localized: $0.displayRepresentation.title) }).count == 1)
        precondition(Set([chat, otherChat, crossAccountChat, secretChat].map { String(localized: $0.displayRepresentation.title) }).count == 3)

        let catalog = FocusFilterCatalog(
            accounts: [.init(id: 1, title: "Same", telegramUserId: 101), .init(id: 1, title: "Renamed", telegramUserId: 101), .init(id: 2, title: "Same", telegramUserId: 202)],
            chats: [
                .init(id: .init(accountId: 1, peerId: 42), title: "Same", telegramChatId: 42),
                .init(id: .init(accountId: 1, peerId: 42), title: "Renamed", telegramChatId: 42),
                .init(id: .init(accountId: 2, peerId: 42), title: "Same", telegramChatId: 42)
            ],
            folders: [
                .init(id: .init(accountId: 1, folderId: 7), title: "Same", peerIds: []),
                .init(id: .init(accountId: 1, folderId: 7), title: "Renamed", peerIds: []),
                .init(id: .init(accountId: 2, folderId: 7), title: "Same", peerIds: [])
            ]
        )
        FocusIntentStorage.displayCatalog = catalog
        let accountQuery = FocusAccountQuery(catalogProvider: { catalog })
        let folderQuery = FocusFolderQuery(catalogProvider: { catalog })
        let chatQuery = FocusChatQuery(catalogProvider: { catalog })
        let reads = FocusIntentStorage.displayReads
        let accounts = try await accountQuery.entities(for: ["1", "01", "2", "3", "3"])
        let folders = try await folderQuery.entities(for: ["1:7", "01:007", "2:7", "3:7", "3:7"])
        let chats = try await chatQuery.entities(for: ["1:42", "01:042", "2:42", "3:42", "3:42"])
        precondition(FocusIntentStorage.displayReads == reads)
        precondition(accounts.map(\.id) == ["1", "2", "3"])
        precondition(folders.map(\.id) == ["1:7", "2:7", "3:7"])
        precondition(chats.map(\.id) == ["1:42", "2:42", "3:42"])
        precondition(String(localized: accounts[2].displayRepresentation.title) == String(localized: "Unavailable account"))
        precondition(String(localized: folders[2].displayRepresentation.title) == String(localized: "Unavailable folder"))
        precondition(String(localized: chats[2].displayRepresentation.title) == String(localized: "Unavailable chat"))
        let suggestedAccounts = try await accountQuery.suggestedEntities()
        let suggestedFolders = try await folderQuery.suggestedEntities()
        let suggestedChats = try await chatQuery.suggestedEntities()
        precondition(suggestedAccounts.map(\.id) == ["1", "2"])
        precondition(suggestedFolders.map(\.id) == ["1:7", "2:7"])
        precondition(suggestedChats.map(\.id) == ["1:42", "2:42"])
        let matchingAccounts = try await accountQuery.entities(matching: "2")
        let matchingFolders = try await folderQuery.entities(matching: "202")
        let matchingChats = try await chatQuery.entities(matching: "42")
        precondition(matchingAccounts.map(\.id) == ["2"])
        precondition(matchingFolders.map(\.id) == ["2:7"])
        precondition(matchingChats.map(\.id) == ["1:42", "2:42"])
    }

    private static func testChatSearchPreservesOrderAndFirstDuplicate() async throws {
        let catalog = FocusFilterCatalog(
            accounts: [.init(id: 2, title: "Équipe", telegramUserId: 7102),
                       .init(id: 1, title: "Personal"),
                       .init(id: 2, title: "Discarded account")],
            chats: [
                .init(id: .init(accountId: 2, peerId: 9), title: "Café", telegramChatId: -4209),
                .init(id: .init(accountId: 1, peerId: 1), title: "Café", telegramChatId: 4201),
                .init(id: .init(accountId: 2, peerId: 9), title: "Discarded chat", telegramChatId: 314),
                .init(id: .init(accountId: 2, peerId: 3), title: "Новости"),
                .init(id: .init(accountId: 7, peerId: 8), title: "Orphan")
            ]
        )
        FocusIntentStorage.displayCatalog = catalog
        let query = FocusChatQuery(catalogProvider: { catalog })
        let all = try await query.suggestedEntities()
        precondition(all.map(\.id) == ["2:9", "1:1", "2:3", "7:8"])
        precondition(String(localized: all[0].displayRepresentation.title) == "Café (-4209)")
        precondition(String(localized: all[0].displayRepresentation.subtitle!) == "Équipe (7102)")
        for (search, expected) in [
            ("  CaFe  ", ["2:9", "1:1"]), ("420", ["2:9", "1:1"]),
            ("equipe", ["2:9", "2:3"]), ("7102", ["2:9", "2:3"]), ("ново", ["2:3"]),
            (String(localized: "Unavailable account"), ["7:8"]),
            ("Discarded", []), ("314", []), ("   ", all.map(\.id))
        ] {
            let matches = try await query.entities(matching: search)
            precondition(matches.map(\.id) == expected, "Unexpected ordered results for \(search)")
        }
    }

    private static func testEmptySearchAndLargeCatalog() async throws {
        let catalog = FocusFilterCatalog(
            accounts: [.init(id: 1, title: "Account", telegramUserId: 101)],
            chats: (1...600).map { index in
                .init(id: .init(accountId: 1, peerId: Int64(index)), title: "Conversation \(index)", telegramChatId: Int64(8_000_000_000 + index))
            },
            folders: [.init(id: .init(accountId: 1, folderId: 7), title: "Work", peerIds: [])]
        )
        let accounts = FocusAccountQuery(catalogProvider: { catalog })
        let folders = FocusFolderQuery(catalogProvider: { catalog })
        let chats = FocusChatQuery(catalogProvider: { catalog })
        for search in ["", " ", " \n\t "] {
            let accountResults = try await accounts.entities(matching: search)
            let folderResults = try await folders.entities(matching: search)
            let chatResults = try await chats.entities(matching: search)
            precondition(accountResults.map(\.id) == ["1"])
            precondition(folderResults.map(\.id) == ["1:7"])
            precondition(chatResults.count == 600)
        }
        let byName = try await chats.entities(matching: " Conversation 600 ")
        let byId = try await chats.entities(matching: "8000000600")
        let unknown = try await chats.entities(matching: "Unknown chat")
        precondition(byName.map(\.id) == ["1:600"])
        precondition(byId.map(\.id) == ["1:600"])
        precondition(unknown.isEmpty)
        let cleared = try await chats.entities(matching: "")
        precondition(cleared.count == 600)
    }

    private static var privateCatalog: FocusFilterCatalog {
        FocusFilterCatalog(
            accounts: [.init(id: -71, title: "Private account", telegramUserId: 6_123_456_789)],
            chats: [.init(id: .init(accountId: -71, peerId: 42), title: "Private chat", telegramChatId: 42)],
            folders: [.init(id: .init(accountId: -71, folderId: 7), title: "Private folder", peerIds: [42])]
        )
    }

    private static func expectLocked<Value>(_ operation: () async throws -> Value) async throws {
        do {
            _ = try await operation()
            preconditionFailure("Browsing while locked must require unlocking Telegram")
        } catch FocusStorageError.locked {
        }
    }

    private static func expectRedacted(_ label: DisplayRepresentation?, title: LocalizedStringResource) {
        guard let label else { preconditionFailure("Missing placeholder for a saved selection") }
        precondition(String(localized: label.title) == String(localized: title))
        precondition(label.subtitle == nil)
    }

    private static func testDeniedQueriesDoNotReadCatalog() async throws {
        let source = TestCatalogSource(catalog: privateCatalog)
        let provider: @Sendable () -> FocusFilterCatalog = { source.loadCatalog() }
        let accounts = FocusAccountQuery(catalogProvider: provider, accessState: { .locked })
        let folders = FocusFolderQuery(catalogProvider: provider, accessState: { .locked })
        let chats = FocusChatQuery(catalogProvider: provider, accessState: { .locked })
        try await expectLocked { try await accounts.suggestedEntities() }
        try await expectLocked { try await folders.suggestedEntities() }
        try await expectLocked { try await chats.suggestedEntities() }
        for search in ["Private", "6123456789", "42", "", " \n\t "] {
            try await expectLocked { try await accounts.entities(matching: search) }
            try await expectLocked { try await folders.entities(matching: search) }
            try await expectLocked { try await chats.entities(matching: search) }
        }
        let restoredAccounts = try await accounts.entities(for: ["-71", "-071", "invalid"])
        let restoredFolders = try await folders.entities(for: ["-71:7", "-071:007", "invalid"])
        let restoredChats = try await chats.entities(for: ["-71:42", "-071:042", "invalid"])
        precondition(restoredAccounts.map(\.id) == ["-71"])
        precondition(restoredFolders.map(\.id) == ["-71:7"])
        precondition(restoredChats.map(\.id) == ["-71:42"])
        precondition(source.reads == 0)
    }

    private static func testRevocationDuringQueries() async throws {
        for allowedChecks in [1, 2] {
            let permission = TestCatalogPermission()
            let source = TestCatalogSource(catalog: privateCatalog)
            let provider: @Sendable () -> FocusFilterCatalog = { source.loadCatalog() }
            let access: @Sendable () -> Bool = { permission.isAllowed() }
            let accounts = FocusAccountQuery(catalogProvider: provider, accessState: { access() ? .accessible : .locked })
            let folders = FocusFolderQuery(catalogProvider: provider, accessState: { access() ? .accessible : .locked })
            let chats = FocusChatQuery(catalogProvider: provider, accessState: { access() ? .accessible : .locked })
            let browse: [() async throws -> Void] = [
                { _ = try await accounts.suggestedEntities() },
                { _ = try await folders.suggestedEntities() },
                { _ = try await chats.suggestedEntities() },
                { _ = try await accounts.entities(matching: "Private") },
                { _ = try await folders.entities(matching: "Private") },
                { _ = try await chats.entities(matching: "Private") },
                { _ = try await accounts.entities(matching: "") },
                { _ = try await folders.entities(matching: "") },
                { _ = try await chats.entities(matching: "") }
            ]
            for query in browse {
                permission.allow(true, checks: allowedChecks)
                try await expectLocked(query)
            }
            precondition(source.reads == browse.count)
            permission.allow(true)
            let visible = try await chats.suggestedEntities()
            precondition(visible.map(\.id) == ["-71:42"])
        }
    }

    private static func testExistingDisplaysAndRulesWhileDenied(_ state: FocusCatalogAccessState) async throws {
        defer {
            FocusIntentStorage.catalogAccessState = .accessible
            FocusIntentStorage.repository = nil
        }
        let catalog = privateCatalog
        FocusIntentStorage.displayCatalog = catalog
        let accountQuery = FocusAccountQuery(catalogProvider: { catalog })
        let folderQuery = FocusFolderQuery(catalogProvider: { catalog })
        let chatQuery = FocusChatQuery(catalogProvider: { catalog })
        let accounts = try await accountQuery.suggestedEntities()
        let folders = try await folderQuery.suggestedEntities()
        let chats = try await chatQuery.suggestedEntities()
        let intent = TelegramFocusFilter()
        intent.accounts = Set(accounts)
        intent.folders = Set(folders)
        intent.chats = Set(chats)
        intent.mode = .excludeSelected
        intent.effect = .both
        let configuration = intent.configuration
        let predicate = intent.appContext.notificationFilterPredicate
        FocusIntentStorage.catalogAccessState = state
        let hiddenAccount: LocalizedStringResource = state == .locked ? "Locked account" : "Unavailable account"
        let hiddenFolder: LocalizedStringResource = state == .locked ? "Locked folder" : "Unavailable folder"
        let hiddenChat: LocalizedStringResource = state == .locked ? "Locked chat" : "Unavailable chat"
        expectRedacted(accounts[0].displayRepresentation, title: hiddenAccount)
        expectRedacted(folders[0].displayRepresentation, title: hiddenFolder)
        expectRedacted(chats[0].displayRepresentation, title: hiddenChat)
        let accountLabels = try await accountQuery.displayRepresentations(for: accounts.map(\.id))
        let folderLabels = try await folderQuery.displayRepresentations(for: folders.map(\.id))
        let chatLabels = try await chatQuery.displayRepresentations(for: chats.map(\.id))
        expectRedacted(accountLabels["-71"], title: hiddenAccount)
        expectRedacted(folderLabels["-71:7"], title: hiddenFolder)
        expectRedacted(chatLabels["-71:42"], title: hiddenChat)
        precondition(String(localized: intent.displayRepresentation.title) == String(localized: "Filter Telegram"))
        precondition(String(localized: intent.displayRepresentation.subtitle!) == String(localized: "Exclude Selected"))
        precondition(intent.configuration == configuration)
        precondition(intent.appContext.notificationFilterPredicate == predicate)
        let restoredAccounts = try await accountQuery.entities(for: accounts.map(\.id))
        let restoredFolders = try await folderQuery.entities(for: folders.map(\.id))
        let restoredChats = try await chatQuery.entities(for: chats.map(\.id))
        intent.accounts = Set(restoredAccounts)
        intent.folders = Set(restoredFolders)
        intent.chats = Set(restoredChats)
        precondition(intent.configuration == configuration)
        precondition(intent.appContext.notificationFilterPredicate == predicate)
        let repository = TestRepository()
        FocusIntentStorage.repository = repository
        _ = try await intent.perform()
        precondition(repository.configurations == [configuration])
        precondition(Set(accounts + restoredAccounts).count == 1)
        precondition(Set(folders + restoredFolders).count == 1)
        precondition(Set(chats + restoredChats).count == 1)
        FocusIntentStorage.catalogAccessState = .accessible
        precondition(String(localized: restoredAccounts[0].displayRepresentation.title) == "Private account (6123456789)")
        precondition(String(localized: restoredFolders[0].displayRepresentation.title) == "Private folder")
        precondition(String(localized: restoredChats[0].displayRepresentation.title) == "Private chat (42)")
        precondition(String(localized: chats[0].displayRepresentation.title) == "Private chat (42)")
    }

    private static func testSavedChatRedisplay() async throws {
        FocusIntentStorage.displayCatalog = privateCatalog
        let query = FocusChatQuery(catalogProvider: { privateCatalog })
        let selected = try await query.suggestedEntities()
        let savedIds = selected.map(\.id)
        FocusIntentStorage.displayCatalog = FocusFilterCatalog()
        let reopened = FocusChatQuery()
        let restored = try await reopened.entities(for: savedIds)
        precondition(restored == selected)
        expectRedacted(restored[0].displayRepresentation, title: "Unavailable chat")

        FocusIntentStorage.displayCatalog = privateCatalog
        let labels = try await reopened.displayRepresentations(for: savedIds)
        precondition(String(localized: labels["-71:42"]!.title) == "Private chat (42)")
        precondition(String(localized: labels["-71:42"]!.subtitle!) == "Private account (6123456789)")
        precondition(String(localized: restored[0].displayRepresentation.title) == "Private chat (42)")

        FocusIntentStorage.displayCatalog = FocusFilterCatalog(
            accounts: [.init(id: -71, title: "Updated account", telegramUserId: 6_123_456_789)],
            chats: [.init(id: .init(accountId: -71, peerId: 42), title: "Renamed", telegramChatId: 42)]
        )
        let updated = try await reopened.displayRepresentations(for: savedIds)
        precondition(String(localized: updated["-71:42"]!.title) == "Renamed (42)")
        precondition(String(localized: restored[0].displayRepresentation.title) == "Renamed (42)")
        precondition(String(localized: restored[0].displayRepresentation.subtitle!) == "Updated account (6123456789)")

        FocusIntentStorage.displayCatalog = FocusFilterCatalog(accounts: privateCatalog.accounts)
        let removed = try await reopened.displayRepresentations(for: savedIds)
        expectRedacted(removed["-71:42"], title: "Unavailable chat")
        expectRedacted(restored[0].displayRepresentation, title: "Unavailable chat")
        let intent = TelegramFocusFilter()
        intent.chats = Set(restored)
        precondition(intent.configuration.chatIds == [.init(accountId: -71, peerId: 42)])
    }

    static func main() async throws {
        try await testDeniedQueriesDoNotReadCatalog()
        try await testRevocationDuringQueries()
        try await testExistingDisplaysAndRulesWhileDenied(.locked)
        try await testExistingDisplaysAndRulesWhileDenied(.unavailable)
        try await testSavedChatRedisplay()
        try await testFolderAccountIdentifiers()
        try await testTelegramChatIdentifiers()
        try await testTelegramAccountIdentifiers()
        try await testLegacyAccountIdentifiers()
        try await testChatSearchPreservesOrderAndFirstDuplicate()
        try await testEmptySearchAndLargeCatalog()
        try await testUniqueSelections()
        let catalog = FocusFilterCatalog(
            accounts: [.init(id: 1, title: "Work"), .init(id: 2, title: "Personal")],
            chats: [
                .init(id: .init(accountId: 1, peerId: 42), title: "Work Chat"),
                .init(id: .init(accountId: 2, peerId: 42), title: "Personal Chat"),
                .init(id: .init(accountId: 1, peerId: 4_294_967_338), title: "Secret Chat")
            ],
            folders: [
                .init(id: .init(accountId: 1, folderId: 7), title: "Work Folder", peerIds: [42]),
                .init(id: .init(accountId: 2, folderId: 7), title: "Personal Folder", peerIds: [42])
            ]
        )
        FocusIntentStorage.displayCatalog = catalog
        let catalogSource = TestCatalogSource(catalog: catalog)
        let provider: @Sendable () -> FocusFilterCatalog = { catalogSource.loadCatalog() }
        let accountQuery = FocusAccountQuery(catalogProvider: provider)
        let folderQuery = FocusFolderQuery(catalogProvider: provider)
        let chatQuery = FocusChatQuery(catalogProvider: provider)
        let accounts = try await accountQuery.entities(for: ["1", "2", "3", "invalid"])
        precondition(accounts.map(\.id) == ["1", "2", "3"])
        precondition(accounts.map { String(localized: $0.displayRepresentation.title) } == ["Work", "Personal", String(localized: "Unavailable account")])
        let folders = try await folderQuery.entities(for: ["1:7", "2:7", "1:999", "3:7", "invalid", "1:2:3"])
        precondition(folders.map(\.id) == ["1:7", "2:7", "1:999", "3:7"])
        precondition(folders.map { String(localized: $0.displayRepresentation.title) } == ["Work Folder", "Personal Folder", String(localized: "Unavailable folder"), String(localized: "Unavailable folder")])
        precondition(folders.map { $0.displayRepresentation.subtitle.map { String(localized: $0) } } == ["Work", "Personal", nil, nil])
        let chats = try await chatQuery.entities(for: ["1:42", "2:42", "1:4294967338", "1:999", "3:42", "invalid", "1:2:3"])
        precondition(chats.map(\.id) == ["1:42", "2:42", "1:4294967338", "1:999", "3:42"])
        precondition(chats.map { String(localized: $0.displayRepresentation.title) } == ["Work Chat", "Personal Chat", "Secret Chat", String(localized: "Unavailable chat"), String(localized: "Unavailable chat")])
        precondition(chats.map { $0.displayRepresentation.subtitle.map { String(localized: $0) } } == ["Work", "Personal", "Work", nil, nil])
        precondition(catalogSource.reads == 0)
        let suggestedAccounts = try await accountQuery.suggestedEntities()
        let suggestedFolders = try await folderQuery.suggestedEntities()
        let suggestedChats = try await chatQuery.suggestedEntities()
        precondition(suggestedAccounts.map(\.id) == ["1", "2"])
        precondition(suggestedFolders.map(\.id) == ["1:7", "2:7"])
        precondition(suggestedChats.map(\.id) == ["1:42", "2:42", "1:4294967338"])
        let matchingAccounts = try await accountQuery.entities(matching: "work")
        let matchingFolders = try await folderQuery.entities(matching: "personal")
        let matchingChats = try await chatQuery.entities(matching: "work")
        precondition(matchingAccounts.map(\.id) == ["1"])
        precondition(matchingFolders.map(\.id) == ["2:7"])
        precondition(matchingChats.map(\.id) == ["1:42", "1:4294967338"])
        precondition(catalogSource.reads == 6)

        precondition(FocusEffectParameter.notifications.filterEffect == .notifications)
        precondition(FocusEffectParameter.chatList.filterEffect == .chatList)
        precondition(FocusEffectParameter.both.filterEffect == .both)
        precondition(FocusModeParameter.allowSelected.filterMode == .allowSelected)
        precondition(FocusModeParameter.excludeSelected.filterMode == .excludeSelected)
        let intent = TelegramFocusFilter()
        precondition(intent.configuration == FocusFilterConfiguration())
        intent.accounts = Set(accounts + [FocusAccountEntity(id: "invalid")])
        intent.folders = Set(folders + [FocusFolderEntity(id: "invalid")])
        intent.chats = Set(chats + [FocusChatEntity(id: "invalid")])
        intent.mode = .excludeSelected
        intent.effect = .both
        let configuration = intent.configuration
        precondition(configuration.accountIds == [1, 2, 3])
        precondition(configuration.chatIds == Set(chats.compactMap { FocusChatIdentifier(rawValue: $0.id) }))
        precondition(configuration.folderIds == Set(folders.compactMap { FocusFolderIdentifier(rawValue: $0.id) }))
        precondition(configuration.mode == .excludeSelected && configuration.effect == .both)
        let repository = TestRepository()
        FocusIntentStorage.repository = repository
        _ = try await intent.perform()
        precondition(repository.configurations == [configuration])
        repository.failWrites = true
        do {
            _ = try await intent.perform()
            preconditionFailure("Persistence failure must reach the intent caller")
        } catch TestFailure.persistence {
            precondition(repository.configurations == [configuration])
        }
        print("PASS: Telegram user IDs, stable local identity, legacy catalogs, unique Focus selections, queries, configuration, persistence errors and locked-catalog privacy")
    }
}
