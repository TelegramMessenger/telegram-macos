import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentArchiveSettings: Equatable {
    public var autoArchiveNonContacts: Bool
    public var keepUnmuted: Bool
    public var keepFolders: Bool

    public init(autoArchiveNonContacts: Bool, keepUnmuted: Bool, keepFolders: Bool) {
        self.autoArchiveNonContacts = autoArchiveNonContacts
        self.keepUnmuted = keepUnmuted
        self.keepFolders = keepFolders
    }

    var json: [String: Any] {
        return ["auto_archive_non_contacts": autoArchiveNonContacts, "keep_unmuted": keepUnmuted, "keep_folders": keepFolders]
    }
}

public protocol LocalAgentArchiveSettingsEnvironment: AnyObject {
    func archiveSettings() -> LocalAgentArchiveSettings?
    func setArchiveSettings(_ settings: LocalAgentArchiveSettings, from current: LocalAgentArchiveSettings) -> String?
}

public extension LocalAgentArchiveSettingsEnvironment {
    func archiveSettings() -> LocalAgentArchiveSettings? {
        return nil
    }

    func setArchiveSettings(_ settings: LocalAgentArchiveSettings, from current: LocalAgentArchiveSettings) -> String? {
        return "archive settings are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performArchiveSettings(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "archive_settings" else {
            return nil
        }
        guard let current = environment.archiveSettings() else {
            return .failure(.failed(L10n.archiveSettingsActionsSettingsLoadFailed))
        }
        var wanted = current
        if let value = params["auto_archive_non_contacts"] as? Bool {
            wanted.autoArchiveNonContacts = value
        }
        if let value = params["keep_unmuted"] as? Bool {
            wanted.keepUnmuted = value
        }
        if let value = params["keep_folders"] as? Bool {
            wanted.keepFolders = value
        }
        guard wanted != current else {
            return .success(current.json.merging(["note": "Pass auto_archive_non_contacts, keep_unmuted or keep_folders to change them."]) { value, _ in value })
        }
        var changes: [String] = []
        if wanted.autoArchiveNonContacts != current.autoArchiveNonContacts {
            changes.append(wanted.autoArchiveNonContacts ? L10n.archiveSettingsActionsArchiveNonContacts : L10n.archiveSettingsActionsStopArchivingNonContacts)
        }
        if wanted.keepUnmuted != current.keepUnmuted {
            changes.append(wanted.keepUnmuted ? L10n.archiveSettingsActionsKeepUnmutedArchived : L10n.archiveSettingsActionsUnarchiveUnmuted)
        }
        if wanted.keepFolders != current.keepFolders {
            changes.append(wanted.keepFolders ? L10n.archiveSettingsActionsKeepFoldersArchived : L10n.archiveSettingsActionsUnarchiveFolders)
        }
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.archiveSettingsActionsChangeArchiveSettings, text: L10n.archiveSettingsActionsRequestedChanges + changes.joined(separator: ", ") + ".", actionTitle: L10n.archiveSettingsActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.environment.setArchiveSettings(wanted, from: current).map { .failure(.failed($0)) } ?? .success(wanted.json)
        }
    }
}

extension TelegramAgentEnvironment {
    func archiveSettings() -> LocalAgentArchiveSettings? {
        guard let settings = wait(context.engine.privacy.requestAccountPrivacySettings() |> take(1), timeout: 20)?.globalSettings else {
            return nil
        }
        return LocalAgentArchiveSettings(autoArchiveNonContacts: settings.automaticallyArchiveAndMuteNonContacts, keepUnmuted: settings.keepArchivedUnmuted, keepFolders: settings.keepArchivedFolders)
    }

    func setArchiveSettings(_ settings: LocalAgentArchiveSettings, from current: LocalAgentArchiveSettings) -> String? {
        let privacy = context.engine.privacy
        var updates: [Signal<Never, NoError>] = []
        if settings.autoArchiveNonContacts != current.autoArchiveNonContacts {
            updates.append(privacy.updateAccountAutoArchiveChats(value: settings.autoArchiveNonContacts))
        }
        if settings.keepUnmuted != current.keepUnmuted {
            updates.append(privacy.updateAccountKeepArchivedUnmuted(value: settings.keepUnmuted))
        }
        if settings.keepFolders != current.keepFolders {
            updates.append(privacy.updateAccountKeepArchivedFolders(value: settings.keepFolders))
        }
        for update in updates {
            if finish(update, timeout: 20) == nil {
                return L10n.archiveSettingsActionsChangeTimedOut
            }
        }
        return nil
    }
}
