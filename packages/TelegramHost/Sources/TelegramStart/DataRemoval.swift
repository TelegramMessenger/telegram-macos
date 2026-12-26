import ApiCredentials
import BuildConfig
import Foundation
import PlatformServices

public extension TelegramStart {
    static func removeData(in folder: URL, warn: (String) -> Void) throws {
        guard try DataRemoval.remove(folder, secrets: Platform.current.secrets, warn: warn) else { return }
        if folder.standardizedFileURL.path == home.standardizedFileURL.path { try DataRemoval.removeSharedFiles() }
    }
}

enum DataRemoval {
    enum Failure: Error, Equatable, CustomStringConvertible {
        case foreign(String), left(String)

        var description: String {
            switch self {
            case let .foreign(path): "\(path) wasn't made by Telegram, so nothing in it was removed"
            case let .left(path): "Telegram couldn't remove \(path), close the programs that use it and try again"
            }
        }
    }

    @discardableResult static func remove(_ folder: URL, secrets: PlatformSecrets, warn: (String) -> Void) throws -> Bool {
        guard PlatformFiles.kind(folder) != .missing else { return false }
        guard PlatformFiles.kind(folder) == .directory, StartFolder.isMarked(folder) else { throw Failure.foreign(folder.path) }
        let isKeyRemoved = try erase(folder, secrets: secrets)
        try? FileManager.default.removeItem(at: folder)
        guard PlatformFiles.kind(folder) == .missing else { throw Failure.left(folder.path) }
        if !isKeyRemoved { warn("The system keyring didn't answer, so the key of the removed databases may still be in it") }
        return true
    }

    private static func erase(_ folder: URL, secrets: PlatformSecrets) throws -> Bool {
        guard let lock = try PlatformFileLock.hold(folder.appendingPathComponent("lock").path) else { throw StartAccounts.AlreadyRunning() }
        return try withExtendedLifetime(lock) {
            guard writeLocalWipeMarker(rootPath: folder.path) else { throw Failure.left(folder.path) }
            let isKeyRemoved = DatabaseKey.forget(in: folder, secrets: secrets)
            guard performPendingLocalWipe(rootPath: folder.path, keeping: StartFolder.kept, deleteDeviceKey: { _ in isKeyRemoved }) == .wiped(deviceKeyDeleted: isKeyRemoved),
                  removeLocalWipeLeftovers(rootPath: folder.path) == 0 else { throw Failure.left(folder.path) }
            return isKeyRemoved
        }
    }

    static func removeSharedFiles() throws {
        #if os(Linux) || os(Windows)
        let files = FileManager.default, data = files.urls(for: .applicationSupportDirectory, in: .userDomainMask), caches = files.urls(for: .cachesDirectory, in: .userDomainMask)
        let desktop = data.map { $0.appendingPathComponent("org.telegram.loom.desktop") }
        let shared = data.map { $0.appendingPathComponent(ApiEnvironment.group) } + caches.map { $0.appendingPathComponent("org.telegram.desktop-notifications") } + desktop.map { $0.appendingPathComponent("Web") }
        for folder in shared where PlatformFiles.kind(folder) != .missing {
            try? files.removeItem(at: folder)
            guard PlatformFiles.kind(folder) == .missing else { throw Failure.left(folder.path) }
        }
        desktop.flatMap { [$0.appendingPathComponent("Secrets"), $0] }.forEach(PlatformFiles.removeDirectory)
        guard UserDefaults.removeSettings() else { throw Failure.left("the settings") }
        #endif
    }
}
