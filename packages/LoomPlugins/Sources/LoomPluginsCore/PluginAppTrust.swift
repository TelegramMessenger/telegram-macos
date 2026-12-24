import LoomCompilerXPC
import LoomCore
import LoomTelegram

extension LoomPluginPackage {
    package static let unsignedMembers: Set<String> = ["signature.json", "integrity.sha256"]

    package static var allowsAppTrust: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }
}

extension LoomPluginLibraries {
    private static let appLibrarySet = declarations().merged(with: LoomTelegramLibraries.registry()).refusingSensitive()

    public static func appDeclarations() -> LoomLibraries {
        appLibrarySet
    }
}
