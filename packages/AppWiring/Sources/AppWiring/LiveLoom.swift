#if DEBUG
import Foundation
import InputDataUI
import LoomTelegram
import LoomTelegramAPI
import LoomTools
import LoomUI

public enum LiveLoom {
    public static var appearance: LoomUIContext.LiveAppearance? { LoomLiveRegistry.shared?.liveAppearance }

    @discardableResult
    public static func install(resolver: @escaping () -> LoomScreenResolver, strings: @escaping (URL) -> [String: [String: String]]?) -> LoomLiveRegistry? {
        LoomScreenSource.developmentResolver = resolver
        guard let root = checkout() else { return nil }
        let prelude = root.appendingPathComponent(LoomPrelude.repositoryPath), families = root.appendingPathComponent(LoomPrelude.familiesRepositoryPath, isDirectory: true)
        let catalog = root.appendingPathComponent(LoomTelegramLibraries.repositoryPath), texts = root.appendingPathComponent("Telegram-Mac")
        let libraries = LoomTelegramLibraries.registry()
        libraries.declare(TelegramReadLibrary.declaration)
        let registry = LoomLiveRegistry(root: root, prelude: LoomPrelude.telegram, preludePath: LoomPrelude.repositoryPath, preludeFamiliesPath: LoomPrelude.familiesRepositoryPath,
                                        libraries: libraries, readPrelude: {
            (try? String(contentsOf: prelude, encoding: .utf8)).map { LoomPrelude.expand(LoomPrelude.assemble($0, families: families)) }
        }, librariesPath: LoomTelegramLibraries.repositoryPath, readLibraries: {
            do {
                let libraries = try LoomTelegramLibraries.registry(catalog: Data(contentsOf: catalog))
                libraries.declare(TelegramReadLibrary.declaration)
                return libraries
            } catch {
                NSLog("Loom checkout %@: %@", LoomTelegramLibraries.repositoryPath, String(describing: error))
                return nil
            }
        }, readStrings: { strings(texts) }, checkoutCompiler: LoomTelegramLibraries.compileCheckout)
        LoomLiveRegistry.shared = registry
        LoomScreenSource.liveDocuments = (registry.revisions, registry.register)
        LoomScreenResolver.developmentPrelude = { registry.prelude }
        LoomModalChromeLiveReload.install()
        return registry
    }

    private static func checkout() -> URL? {
        if let path = ProcessInfo.processInfo.environment["TG_LOOM_SOURCE_ROOT"] { return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true) }
        let starts = [URL(fileURLWithPath: #filePath), URL(fileURLWithPath: FileManager.default.currentDirectoryPath)]
        return starts.lazy.flatMap { sequence(first: $0) { $0.deletingLastPathComponent() }.prefix(64) }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("packages/Loom/Package.swift").path) }
    }
}
#endif
