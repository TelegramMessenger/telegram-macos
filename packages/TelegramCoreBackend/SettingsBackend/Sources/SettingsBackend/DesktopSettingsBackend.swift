import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore

public enum DesktopSettingsBackend {
    public static let device = SettingsTable()
    private static let accounts = Atomic(value: [Int64: SettingsTable]())
    private static let accountOpening = NSLock()
    private static let absent: SettingsTable = { let table = SettingsTable(); table.close(); return table }()
    private static let recordsKey = "legacyAccountRecords"
    private static let deviceKey = applicationSpecificSharedDataKey(101)
    private static let accountKey = applicationSpecificPreferencesKey(101)

    private static func launchCopy(_ folder: URL) -> URL { folder.appendingPathComponent("desktop-window-settings.json") }

    public static func prepareWindow(in folder: URL) {
        device.restore(SettingsMigration.window(launchCopy(folder)) { UserDefaults.settings })
    }

    public static func flush() {
        device.flush()
        for table in accounts.with({ $0.values }) { table.flush() }
    }

    private struct Record: Codable { let payload: Data }
    private static func entry(_ fields: SettingsTable.Fields) -> EnginePreferencesEntry? {
        (try? JSONEncoder().encode(fields)).flatMap { EnginePreferencesEntry(Record(payload: $0)) }
    }

    private static func restore(_ entry: EnginePreferencesEntry?, migrate: () -> SettingsTable.Fields = { [:] }) -> SettingsTable.Fields {
        guard let entry else { return migrate() }
        return entry.get(Record.self).flatMap { try? JSONDecoder().decode(SettingsTable.Fields.self, from: $0.payload) } ?? [:]
    }

    private static func merging(_ entry: EnginePreferencesEntry?, edits: SettingsTable.Fields, keys: Set<String>) -> SettingsTable.Fields {
        var fields = restore(entry)
        for key in keys { fields[key] = edits[key] }
        return fields
    }

    private static func saveWindow(_ fields: SettingsTable.Fields, in folder: URL) {
        let launch = fields.filter { SettingsMigration.launchKeys.contains($0.key) }
        let file = launchCopy(folder)
        if let stored = try? Data(contentsOf: file), (try? JSONDecoder().decode(SettingsTable.Fields.self, from: stored)) == launch { return }
        if let data = try? JSONEncoder().encode(launch) { try? data.write(to: file, options: .atomic) }
    }

    private static func commit<T>(_ signal: Signal<T, NoError>) {
        let saved = DispatchSemaphore(value: 0)
        _ = signal.startStandalone(completed: { saved.signal() })
        saved.wait()
    }

    public static func open(_ manager: AccountManager<TelegramAccountManagerTypes>, in folder: URL, legacy: @escaping () -> [String: Any] = { UserDefaults.settings.dictionaryRepresentation() }) {
        device.flush()
        commit(manager.transaction { transaction in
            let entry = transaction.getSharedData(deviceKey)
            let values = restore(entry) {
                var fields = SettingsMigration.device(legacy())
                let loggedOut = TelegramAccountRecordAttribute.loggedOut(LoggedOutAccountAttribute())
                var accounts = transaction.getRecords().filter { !$0.attributes.contains(loggedOut) }.map { $0.id.int64 }.sorted()
                if let current = transaction.getCurrent()?.0.int64, let index = accounts.firstIndex(of: current) { accounts.swapAt(0, index) }
                fields[recordsKey] = try? JSONEncoder().encode([accounts])
                return fields
            }
            if entry == nil { transaction.updateSharedData(deviceKey) { _ in Self.entry(values) } }
            device.restore(values) { edits, keys in
                commit(manager.transaction { transaction in
                    transaction.updateSharedData(deviceKey) { entry in
                        let result = merging(entry, edits: edits, keys: keys)
                        if !keys.isDisjoint(with: SettingsMigration.launchKeys) { saveWindow(result, in: folder) }
                        return Self.entry(result)
                    }
                })
            }
            saveWindow(values, in: folder)
        })
    }

    public static func open(_ engine: TelegramEngine, legacy: @escaping () -> [String: Any] = { UserDefaults.settings.dictionaryRepresentation() }) {
        let record = engine.account.id.int64
        accountOpening.lock()
        defer { accountOpening.unlock() }
        guard accounts.with({ $0[record] == nil }) else { return }
        let table = SettingsTable(), peer = engine.account.peerId.toInt64()
        commit(engine.preferences.update(id: accountKey) { entry in
            let values = restore(entry) {
                SettingsMigration.account(legacy(), record: record, peer: peer, records: device.value(recordsKey) ?? [])
            }
            table.restore(values) { edits, keys in
                commit(engine.preferences.update(id: accountKey) { entry in Self.entry(merging(entry, edits: edits, keys: keys)) })
            }
            return entry ?? Self.entry(values)
        })
        _ = accounts.modify { $0.merging([record: table]) { _, new in new } }
    }

    public static func account(_ id: Int64) -> SettingsTable { accounts.with { $0[id] } ?? absent }
    public static func removeAccount(_ id: Int64) {
        close(id)
        device.update(recordsKey) { (records: [Int64?]?) in records?.map { $0 == id ? nil : $0 } }
        device.update("_default_account_id") { $0 == id ? nil : $0 }
    }

    public static func close(_ id: Int64) {
        accountOpening.lock()
        defer { accountOpening.unlock() }
        accounts.with { $0[id] }?.close()
        _ = accounts.modify { $0.filter { $0.key != id } }
    }
}
