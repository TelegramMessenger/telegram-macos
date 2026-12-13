import AppIntents
import FocusFilterCore
import FocusFilterInfrastructure
import Foundation

struct FocusAccountEntity: AppEntity, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Telegram Account")
    static let defaultQuery = FocusAccountQuery()

    let id: String

    var displayRepresentation: DisplayRepresentation {
        FocusEntityDisplay.account.representation(for: id)
    }
}

struct FocusAccountQuery: EntityStringQuery {
    private let catalogAccess: FocusEntityCatalogAccess

    init() {
        self.catalogAccess = .live
    }

    init(catalogProvider: @escaping @Sendable () -> FocusFilterCatalog, accessState: @escaping @Sendable () -> FocusCatalogAccessState = { FocusIntentStorage.catalogAccessState }) {
        self.catalogAccess = FocusEntityCatalogAccess(catalogProvider: catalogProvider, accessState: accessState)
    }

    func entities(for identifiers: [String]) async throws -> [FocusAccountEntity] {
        FocusIntentStorage.withRequest {
            savedIdentifiers(identifiers) { Int64($0).map { String($0) } }.map(FocusAccountEntity.init(id:))
        }
    }

    func displayRepresentations(for identifiers: [String]) async throws -> [String: DisplayRepresentation] {
        FocusEntityDisplay.account.representations(for: identifiers)
    }

    func suggestedEntities() async throws -> [FocusAccountEntity] {
        try await entities(matching: "")
    }

    func entities(matching string: String) async throws -> [FocusAccountEntity] {
        try FocusIntentStorage.withRequest {
            try catalogAccess.browse { $0.accounts(matching: string.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }
}

struct FocusFolderEntity: AppEntity, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Telegram Folder")
    static let defaultQuery = FocusFolderQuery()

    let id: String

    var displayRepresentation: DisplayRepresentation {
        FocusEntityDisplay.folder.representation(for: id)
    }
}

struct FocusFolderQuery: EntityStringQuery {
    private let catalogAccess: FocusEntityCatalogAccess

    init() {
        self.catalogAccess = .live
    }

    init(catalogProvider: @escaping @Sendable () -> FocusFilterCatalog, accessState: @escaping @Sendable () -> FocusCatalogAccessState = { FocusIntentStorage.catalogAccessState }) {
        self.catalogAccess = FocusEntityCatalogAccess(catalogProvider: catalogProvider, accessState: accessState)
    }

    func entities(for identifiers: [String]) async throws -> [FocusFolderEntity] {
        FocusIntentStorage.withRequest {
            savedIdentifiers(identifiers) { FocusFolderIdentifier(rawValue: $0)?.rawValue }.map(FocusFolderEntity.init(id:))
        }
    }

    func displayRepresentations(for identifiers: [String]) async throws -> [String: DisplayRepresentation] {
        FocusEntityDisplay.folder.representations(for: identifiers)
    }

    func suggestedEntities() async throws -> [FocusFolderEntity] {
        try await entities(matching: "")
    }

    func entities(matching string: String) async throws -> [FocusFolderEntity] {
        try FocusIntentStorage.withRequest {
            try catalogAccess.browse { $0.folders(matching: string.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }
}

struct FocusChatEntity: AppEntity, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Telegram Chat")
    static let defaultQuery = FocusChatQuery()

    let id: String

    var displayRepresentation: DisplayRepresentation {
        FocusEntityDisplay.chat.representation(for: id)
    }
}

struct FocusChatQuery: EntityStringQuery {
    private let catalogAccess: FocusEntityCatalogAccess

    init() {
        self.catalogAccess = .live
    }

    init(catalogProvider: @escaping @Sendable () -> FocusFilterCatalog, accessState: @escaping @Sendable () -> FocusCatalogAccessState = { FocusIntentStorage.catalogAccessState }) {
        self.catalogAccess = FocusEntityCatalogAccess(catalogProvider: catalogProvider, accessState: accessState)
    }

    func entities(for identifiers: [String]) async throws -> [FocusChatEntity] {
        FocusIntentStorage.withRequest {
            savedIdentifiers(identifiers) { FocusChatIdentifier(rawValue: $0)?.rawValue }.map(FocusChatEntity.init(id:))
        }
    }

    func displayRepresentations(for identifiers: [String]) async throws -> [String: DisplayRepresentation] {
        FocusEntityDisplay.chat.representations(for: identifiers)
    }

    func suggestedEntities() async throws -> [FocusChatEntity] {
        try await entities(matching: "")
    }

    func entities(matching string: String) async throws -> [FocusChatEntity] {
        try FocusIntentStorage.withRequest {
            try catalogAccess.browse { $0.chats(matching: string.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }
}

private func savedIdentifiers(_ identifiers: [String], normalize: (String) -> String?) -> [String] {
    var seen = Set<String>()
    return identifiers.compactMap(normalize).filter { seen.insert($0).inserted }
}

private struct FocusEntityDisplay {
    let locked: LocalizedStringResource
    let unavailable: LocalizedStringResource
    let resolve: (String, FocusCatalogIndex) -> DisplayRepresentation?

    static let account = Self(locked: "Locked account", unavailable: "Unavailable account") { rawValue, index in
        guard let id = Int64(rawValue), let account = index.catalog.accounts.first(where: { $0.id == id }) else { return nil }
        return DisplayRepresentation(title: focusAccountDisplayTitle(account.title, telegramUserId: account.telegramUserId))
    }

    static let folder = Self(locked: "Locked folder", unavailable: "Unavailable folder") { rawValue, index in
        guard let id = FocusFolderIdentifier(rawValue: rawValue),
              let folder = index.catalog.folders.first(where: { $0.id == id }) else { return nil }
        let account = index.catalog.accountTitle(id.accountId)
        return DisplayRepresentation(title: "\(folder.title)", subtitle: "\(account)")
    }

    static let chat = Self(locked: "Locked chat", unavailable: "Unavailable chat") { rawValue, index in
        guard let id = FocusChatIdentifier(rawValue: rawValue), let chat = index.chat(id) else { return nil }
        let account = index.catalog.accountTitle(id.accountId)
        if let telegramChatId = chat.telegramChatId {
            return DisplayRepresentation(title: "\(chat.title) (\(String(telegramChatId)))", subtitle: "\(account)")
        }
        return DisplayRepresentation(title: "\(chat.title)", subtitle: "\(account)")
    }

    func representation(for id: String) -> DisplayRepresentation {
        render { display in display(id) }
    }

    func representations(for identifiers: [String]) -> [String: DisplayRepresentation] {
        render { display in
            var result: [String: DisplayRepresentation] = [:]
            for id in identifiers where result[id] == nil {
                result[id] = display(id)
            }
            return result
        }
    }

    private func render<Result>(_ project: ((String) -> DisplayRepresentation) -> Result) -> Result {
        FocusIntentStorage.withRequest {
            let result = FocusIntentStorage.withPickerCatalog { index in
                project { id in
                    resolve(id, index) ?? DisplayRepresentation(title: unavailable)
                }
            }
            if let result { return result }
            let title = FocusIntentStorage.catalogAccessState == .locked ? locked : unavailable
            return project { _ in DisplayRepresentation(title: title) }
        }
    }
}

private struct FocusEntityCatalogAccess {
    let catalogProvider: @Sendable () -> FocusFilterCatalog
    let accessState: @Sendable () -> FocusCatalogAccessState

    var isCurrent: @Sendable (FocusFilterCatalog) -> Bool = { _ in true }

    static var live: Self {
        Self(catalogProvider: { FocusIntentStorage.loadCatalog() }, accessState: { FocusIntentStorage.catalogAccessState }, isCurrent: { $0 == FocusIntentStorage.loadCatalog() })
    }

    private func requireAccess() throws {
        switch accessState() {
        case .accessible:
            return
        case .locked:
            throw FocusStorageError.locked
        case .unavailable:
            throw FocusStorageError.verificationUnavailable
        }
    }

    func browse<Result>(_ projection: (FocusFilterCatalog) -> Result) throws -> Result {
        try requireAccess()
        let catalog = catalogProvider()
        try requireAccess()
        let result = projection(catalog)
        try requireAccess()
        guard isCurrent(catalog) else { throw FocusStorageError.verificationUnavailable }
        return result
    }
}

private extension FocusFilterCatalog {
    func accounts(matching search: String) -> [FocusAccountEntity] {
        var seen = Set<Int64>()
        return accounts.compactMap { account in
            guard seen.insert(account.id).inserted,
                  search.isEmpty || account.title.localizedStandardContains(search)
                    || account.telegramUserId.map({ String($0).localizedStandardContains(search) }) == true else { return nil }
            return FocusAccountEntity(id: String(account.id))
        }
    }

    func folders(matching search: String) -> [FocusFolderEntity] {
        var seen = Set<FocusFolderIdentifier>()
        return folders.compactMap { folder in
            guard seen.insert(folder.id).inserted,
                  search.isEmpty || folder.title.localizedStandardContains(search)
                    || accountTitle(folder.id.accountId).localizedStandardContains(search) else { return nil }
            return FocusFolderEntity(id: folder.id.rawValue)
        }
    }

    func chats(matching search: String) -> [FocusChatEntity] {
        var accountMatches: [Int64: Bool] = [:]
        func matchesAccount(_ accountId: Int64) -> Bool {
            if let cached = accountMatches[accountId] { return cached }
            let matches = accountTitle(accountId).localizedStandardContains(search)
            accountMatches[accountId] = matches
            return matches
        }

        var seen = Set<FocusChatIdentifier>()
        return chats.compactMap { chat in
            guard seen.insert(chat.id).inserted,
                  search.isEmpty || matchesAccount(chat.id.accountId) || chat.title.localizedStandardContains(search)
                    || chat.telegramChatId.map({ String($0).localizedStandardContains(search) }) == true else { return nil }
            return FocusChatEntity(id: chat.id.rawValue)
        }
    }

    func accountTitle(_ accountId: Int64) -> String {
        guard let account = accounts.first(where: { $0.id == accountId }) else {
            return String(localized: "Unavailable account")
        }
        return String(localized: focusAccountDisplayTitle(account.title, telegramUserId: account.telegramUserId))
    }
}

private func focusAccountDisplayTitle(_ title: String, telegramUserId: Int64?) -> LocalizedStringResource {
    if let telegramUserId {
        return "\(title) (\(String(telegramUserId)))"
    }
    return "\(title)"
}
