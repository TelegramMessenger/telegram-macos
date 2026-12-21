import Foundation
import LoomAppsCore
import LoomCompilerXPC
import LoomTelegramAPI
import LoomUI

public struct LoomAppCompileFailure: Error, Equatable {
    public let message: String
    public let line: Int
    public let column: Int

    public init(message: String, line: Int = 0, column: Int = 0) {
        self.message = message
        self.line = line
        self.column = column
    }

    public var text: String {
        line > 0 ? "main.loom:\(line):\(column): \(message)" : message
    }
}

public struct LoomAppsHooks {
    public var readBackend: () -> TelegramReadBackend?
    public var writeBackend: () -> TelegramWriteBackend?
    public var confirmer: (LoomAppManifest) -> TelegramWriteConfirmer?
    public var isPeerVisible: (TelegramReadPeerID) -> Bool
    public var openChat: (String, String?) -> Bool
    public var isDark: () -> Bool
    public var consent: (LoomAppManifest, Set<String>, @escaping (Bool) -> Void) -> Void
    public var compile: (String, String) -> Result<Data, LoomAppCompileFailure>

    public init(readBackend: @escaping () -> TelegramReadBackend?,
                writeBackend: @escaping () -> TelegramWriteBackend? = { nil },
                confirmer: @escaping (LoomAppManifest) -> TelegramWriteConfirmer? = { _ in nil },
                isPeerVisible: @escaping (TelegramReadPeerID) -> Bool = { _ in false },
                openChat: @escaping (String, String?) -> Bool = { _, _ in false },
                isDark: @escaping () -> Bool = { false },
                consent: @escaping (LoomAppManifest, Set<String>, @escaping (Bool) -> Void) -> Void = { _, _, done in done(false) },
                compile: @escaping (String, String) -> Result<Data, LoomAppCompileFailure> = LoomAppsHooks.compileInService) {
        self.readBackend = readBackend
        self.writeBackend = writeBackend
        self.confirmer = confirmer
        self.isPeerVisible = isPeerVisible
        self.openChat = openChat
        self.isDark = isDark
        self.consent = consent
        self.compile = compile
    }

    public static func compileInService(_ source: String, _ sourceID: String) -> Result<Data, LoomAppCompileFailure> {
        guard LoomCompilerClient.isServiceBundled else {
            return .failure(LoomAppCompileFailure(message: "The Loom compiler service is not bundled in this build."))
        }
        do {
            let document = try LoomCompilerClient.shared.compilePlugin(source, sourceID: sourceID, modules: { path, _ in
                throw LoomCompilation.Failure(message: "A Loom app is one file, so it can't import \(path).")
            })
            return .success(document.encoded())
        } catch let failure as LoomCompilation.Failure {
            return .failure(LoomAppCompileFailure(message: failure.message, line: failure.line, column: failure.column))
        } catch {
            return .failure(LoomAppCompileFailure(message: String(describing: error)))
        }
    }
}
