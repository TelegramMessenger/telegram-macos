import Foundation
import AccountResetSupport

enum DeveloperAppReset {
    case database
    case databaseAndCache

    func performAndRelaunch(accountBasePath: String, backupStore: DeveloperAppResetBackupStore, relaunch: () throws -> Void) throws {
        do {
            try relaunch()
        } catch {
            try? backupStore.remove()
            throw error
        }
        perform(accountBasePath: accountBasePath)
    }

    func perform(accountBasePath: String, terminate: () -> Void = { exit(0) }) {
        try? FileManager.default.removeItem(atPath: accountBasePath + (self == .database ? "/postbox/db" : "/postbox"))
        terminate()
    }
}
