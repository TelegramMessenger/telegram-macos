import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext
import LoomCore
import LoomTelegram

enum ArchiveSettingsLoomLibrary {
    static func make(context: any AccountContextProtocol, privacy: GlobalPrivacySettings?, update: @escaping (GlobalPrivacySettings) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = ArchiveSettingsStore(context: context, privacy: privacy, update: update)
        libraries.implementSource("archive.settings") { _, _, update in
            store.subscribe(update)
        }
        libraries.implementAction("archive.set") { args, _ in
            guard args.count == 2 else { return }
            store.set(args[0].text, args[1].isTruthy)
        }
        return libraries
    }
}

private final class ArchiveSettingsStore {
    private let context: any AccountContextProtocol
    private let disposable = MetaDisposable()
    private let update: (GlobalPrivacySettings) -> Void
    private var current: GlobalPrivacySettings?
    private var editsBeforeFetch: [WritableKeyPath<GlobalPrivacySettings, Bool>: Bool]? = [:]
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextId = 0

    init(context: any AccountContextProtocol, privacy: GlobalPrivacySettings?, update: @escaping (GlobalPrivacySettings) -> Void) {
        self.context = context
        self.update = update
        self.current = privacy
        disposable.set((context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { [weak self] privacy in
            self?.applyFetched(privacy.globalSettings)
        }))
    }

    deinit {
        disposable.dispose()
    }

    private enum Field: String, CaseIterable {
        case unmuted, folders, newChats

        var model: (key: String, path: WritableKeyPath<GlobalPrivacySettings, Bool>) {
            switch self {
            case .unmuted: return ("keepArchivedUnmuted", \.keepArchivedUnmuted)
            case .folders: return ("keepArchivedFolders", \.keepArchivedFolders)
            case .newChats: return ("automaticallyArchiveAndMuteNonContacts", \.automaticallyArchiveAndMuteNonContacts)
            }
        }
    }

    private func value() -> Value {
        let fields: [(String, Value)] = Field.allCases.compactMap { field in
            let (key, path) = field.model
            let value = current?[keyPath: path] ?? editsBeforeFetch?[path]
            return value.map { (key, .bool($0)) }
        }
        return .record(Dictionary(uniqueKeysWithValues: fields))
    }

    private func applyFetched(_ settings: GlobalPrivacySettings) {
        var merged = settings
        for (key, on) in editsBeforeFetch ?? [:] {
            merged[keyPath: key] = on
        }
        editsBeforeFetch = nil
        publish(merged, persist: merged != settings)
    }

    private func publish(_ settings: GlobalPrivacySettings?, persist: Bool) {
        current = settings
        if persist, let settings {
            _ = context.engine.privacy.updateGlobalPrivacySettings(settings: settings).start()
        }
        let v = value()
        subscribers.values.forEach { $0(v) }
        if let current { update(current) }
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = update
        update(value())
        return { [weak self] in self?.subscribers[id] = nil }
    }

    func set(_ key: String, _ on: Bool) {
        guard let field = Field(rawValue: key) else { return }
        let path = field.model.path
        editsBeforeFetch?[path] = on
        var settings = current
        settings?[keyPath: path] = on
        publish(settings, persist: settings != nil)
    }
}
