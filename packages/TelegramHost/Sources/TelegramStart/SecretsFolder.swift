import Foundation
import PasscodeCore
import PlatformServices

enum WalletSecrets {
    static func open(in folder: URL) {
        #if os(Linux) || os(Android)
        var limit = rlimit(rlim_cur: 0, rlim_max: 0)
        #if os(Android) || canImport(Musl)
        setrlimit(RLIMIT_CORE, &limit)
        #else
        setrlimit(__rlimit_resource_t(RLIMIT_CORE.rawValue), &limit)
        #endif
        #endif
        PasscodeSecrets.use(SecretsFile(file: SecretsFolder(folder: folder)))
        PasscodeSession.setApplicationAvailable(true)
    }

    static func closeOnLock() -> [PlatformObservation] {
        [PlatformWorkspaceEvent.willSleep, .sessionDidResignActive, .screenDidLock].map { event in
            Platform.current.workspace.observe(event) {
                PasscodeCredentialStore.shared.endRetention()
                PasscodeSession.invalidateAll()
            }
        }
    }
}

final class SecretsFolder: SecretsFileAccess {
    private static let maximumLength = 1 << 22

    private let file: URL
    private let lock: URL

    init(folder: URL) {
        file = folder.appendingPathComponent("wallet.secrets", isDirectory: false)
        lock = folder.appendingPathComponent("wallet.secrets.lock", isDirectory: false)
    }

    func contents() throws -> Data? {
        guard PlatformFiles.kind(file) != .missing else { return nil }
        guard let bytes = PlatformFiles.contents(file, maximumLength: Self.maximumLength) else { throw PlatformSecretsError.failed }
        return Data(bytes)
    }

    func save(_ data: Data) throws {
        guard data.count <= Self.maximumLength, [.missing, .file].contains(PlatformFiles.kind(file)), PlatformFiles.save([UInt8](data), to: file) else { throw PlatformSecretsError.failed }
    }

    func remove() throws {
        guard PlatformFiles.removeUnfinished(file) else { throw PlatformSecretsError.failed }
        guard PlatformFiles.kind(file) != .missing else { return }
        guard PlatformFiles.remove(file) else { throw PlatformSecretsError.failed }
    }

    func locked<Value>(_ body: () throws -> Value) throws -> Value {
        try PlatformFiles.withExclusiveLock(at: lock) {
            PlatformFiles.removeUnfinished(file)
            return try body()
        }
    }
}
