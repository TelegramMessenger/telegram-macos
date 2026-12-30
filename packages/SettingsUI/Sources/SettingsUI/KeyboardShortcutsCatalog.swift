import InAppSettings; import Foundation; import PlatformServices
import LoomTools
import InputDataUI

public enum KeyboardShortcutsCatalog {
    public static let screenID = "settings.shortcuts"

    private static var source: LoomScreenSource {
        .bundled(id: screenID, bundle: .module)
    }

    public static func load() -> ShortcutCatalog? {
        ShortcutCatalog(plain: (try? source.bundledDocument())?.meta["shortcuts"]?.json)
    }

    #if DEBUG
    private static var observation: AnyObject?
    #endif

    public static func install() {
        let shortcuts = Shortcuts.shared
        shortcuts.catalogProvider = { load() }
        shortcuts.install(store: Shortcuts.Store(load: { DeviceSettings.keyboardShortcuts }, save: { DeviceSettings.keyboardShortcuts = $0 }))
        #if DEBUG
        observation = source.observeDevelopment { ShortcutCatalog(plain: $0.meta["shortcuts"]?.json).map(shortcuts.setCatalog) }
        #endif
    }
}
