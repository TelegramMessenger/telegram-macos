import Postbox
import TelegramCore

public struct AccountEntry: Equatable {
    public let id: AccountRecordId
    public private(set) var order: Int32 = 0, isTesting = false

    public init?(_ id: AccountRecordId, _ attributes: [TelegramAccountRecordAttribute]) {
        self.id = id
        for attribute in attributes {
            switch attribute {
            case .loggedOut: return nil
            case let .sortOrder(value): order = value.order
            case let .environment(value): if case .test = value.environment { isTesting = true }
            default: break
            }
        }
    }

    public static func available(_ records: [AccountRecord<TelegramAccountRecordAttribute>]) -> [AccountEntry] {
        records.compactMap { AccountEntry($0.id, $0.attributes) }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }
}

public struct AccountEntries: Equatable {
    public let accounts: [AccountEntry], primary: AccountRecordId?, auth: AccountEntry?

    public init(_ view: AccountRecordsView<TelegramAccountManagerTypes>) {
        accounts = AccountEntry.available(view.records)
        primary = view.currentRecord?.id
        auth = view.currentAuthAccount.flatMap { AccountEntry($0.id, $0.attributes) }
    }
}

public extension AccountManagerModifier where Types == TelegramAccountManagerTypes {
    func switchCurrent(to id: AccountRecordId) {
        guard getCurrent()?.0 != id, AccountEntry.available(getRecords()).contains(where: { $0.id == id }) else { return }
        setCurrentId(id)
    }
}
