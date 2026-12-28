import ApiCredentials
import BuildConfig
import Foundation
import PlatformServices

public extension TelegramStart {
    static func removeData(in folder: URL, warn: (String) -> Void) throws {
        guard try DataRemoval.remove(folder, secrets: Platform.current.secrets, warn: warn) else { return }
        if StartFolder.isHome(folder) { try DataRemoval.removeSharedFiles() }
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
        try clear([folder])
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
        #if os(Linux) || os(Android) || os(Windows)
        let files = FileManager.default, data = files.urls(for: .applicationSupportDirectory, in: .userDomainMask), caches = files.urls(for: .cachesDirectory, in: .userDomainMask)
        try clear(data.map { $0.appendingPathComponent(ApiEnvironment.group) } + caches.map { $0.appendingPathComponent("org.telegram.desktop-notifications") })
        try data.forEach(removeProgramFolders)
        guard UserDefaults.removeSettings() else { throw Failure.left("the settings") }
        #endif
    }

    static func removePages(in data: URL, attempts: Int = 1) throws {
        try clear([StartIdentity.id, StartIdentity.earlierID].map { data.appendingPathComponent($0 + "/Web") }, attempts: attempts)
        #if os(Linux)
        try removeEarlierPages(in: data)
        #endif
    }

    static func removeProgramFolders(in data: URL) throws {
        try removePages(in: data)
        for folder in [StartIdentity.id, StartIdentity.earlierID].map(data.appendingPathComponent) {
            let secrets = folder.appendingPathComponent("Secrets")
            PlatformFiles.removeDirectory(secrets)
            if PlatformFiles.kind(secrets) == .missing { try clear([folder.appendingPathComponent("secrets-from-" + StartIdentity.earlierID)]) }
            PlatformFiles.removeDirectory(folder)
        }
    }

    static func removeEarlierPages(in data: URL) throws {
        let folder = data.appendingPathComponent("telegram")
        try clear([folder.appendingPathComponent("web")])
        PlatformFiles.removeDirectory(folder)
    }

    private static func clear(_ items: [URL], attempts: Int = 1) throws {
        items.forEach { try? FileManager.default.removeItem(at: $0) }
        guard let left = items.first(where: { PlatformFiles.kind($0) != .missing }) else { return }
        guard attempts > 1 else { throw Failure.left(left.path) }
        Thread.sleep(forTimeInterval: 0.1)
        try clear(items, attempts: attempts - 1)
    }
}
