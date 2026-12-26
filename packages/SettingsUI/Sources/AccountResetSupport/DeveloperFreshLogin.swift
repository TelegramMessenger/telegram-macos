import Foundation; import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

public enum DeveloperFreshLogin {
    public static let defaultsKey = "DebugFreshLoginEachLaunch"
    static let templateName = "developer-fresh-template"
    static let realPostboxName = "postbox-real"
    static let backupName = "developer-reset-backup"

    public static var isEnabled: Bool {
        UserDefaults.settings.bool(forKey: defaultsKey)
    }

    public static func prepareAccounts(rootPath: String) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: rootPath)) ?? []
        for name in names where name.hasPrefix("account-") {
            let base = rootPath + "/" + name
            if isEnabled {
                prepareFresh(accountBasePath: base)
            } else {
                restoreReal(accountBasePath: base)
            }
        }
    }

    public static func hasTemplate(accountBasePath: String) -> Bool {
        FileManager.default.fileExists(atPath: accountBasePath + "/" + templateName)
    }

    static func prepareFresh(accountBasePath base: String) {
        let manager = FileManager.default
        let template = base + "/" + templateName
        guard manager.fileExists(atPath: template) else {
            return
        }
        let postbox = base + "/postbox"
        let real = base + "/" + realPostboxName
        if manager.fileExists(atPath: real) {
            try? manager.removeItem(atPath: postbox)
        } else if manager.fileExists(atPath: postbox) {
            guard (try? manager.moveItem(atPath: postbox, toPath: real)) != nil else {
                return
            }
        }
        let backup = base + "/" + backupName
        try? manager.removeItem(atPath: backup)
        try? manager.copyItem(atPath: template, toPath: backup)
    }

    static func restoreReal(accountBasePath base: String) {
        let manager = FileManager.default
        let postbox = base + "/postbox"
        let real = base + "/" + realPostboxName
        if manager.fileExists(atPath: real) {
            try? manager.removeItem(atPath: postbox)
            guard (try? manager.moveItem(atPath: real, toPath: postbox)) != nil else {
                return
            }
            try? manager.removeItem(atPath: base + "/" + backupName)
        }
        try? manager.removeItem(atPath: base + "/" + templateName)
    }

    public static func saveTemplate(_ backup: AccountBackupData?, store: DeveloperAppResetBackupStore, accountBasePath: String, accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Bool, NoError> {
        return saveDeveloperAppResetBackup(backup, store: store, accountManager: accountManager)
        |> map { saved -> Bool in
            guard saved else {
                return false
            }
            let manager = FileManager.default
            let template = accountBasePath + "/" + templateName
            try? manager.removeItem(atPath: template)
            guard (try? manager.copyItem(atPath: accountBasePath + "/" + backupName, toPath: template)) != nil else {
                return false
            }
            try? store.remove()
            return true
        }
    }
}
