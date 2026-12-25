import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public final class AppLanguage {
    private let folder: URL
    private let changed: () -> Void
    private let files = Queue(name: "AppLanguage", qos: .utility)
    private var showsColdStartStrings = false

    public init(in folder: URL, changed: @escaping () -> Void = {}) {
        self.folder = folder
        self.changed = changed
        guard let strings = ColdStartStrings.load(from: folder) else { return }
        applyUILocalization(strings.localizationSettings)
        showsColdStartStrings = true
    }

    public func apply(_ prepared: PreparedUILocalization?) {
        if let prepared {
            prepared.apply()
            changed()
        } else if showsColdStartStrings {
            applyUILocalization(ColdStartStrings.englishLocalizationSettings)
        }
        showsColdStartStrings = false
        files.async { [folder, settings = prepared?.settings] in
            ColdStartStrings.store(settings.flatMap(ColdStartStrings.init(settings:)), in: folder)
        }
    }

    public func follow(_ accountManager: AccountManager<TelegramAccountManagerTypes>, after launch: LaunchLocalization = LaunchLocalization(nil)) -> Disposable {
        let applied = AppliedLocalization(launch), key = SharedDataKeys.localizationSettings
        let stored = accountManager.sharedData(keys: [key]) |> map { view in view.entries[key].map { ($0, LocalizationEntryFingerprint($0)) } }
        return (stored |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            let settings = value.flatMap { applied.update($0, fingerprint: $1) }
            if settings != nil || showsColdStartStrings { apply(settings.map(PreparedUILocalization.init)) }
        })
    }
}
