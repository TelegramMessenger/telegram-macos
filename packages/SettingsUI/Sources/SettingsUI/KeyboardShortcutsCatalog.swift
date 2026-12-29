import InAppSettings; import Foundation; import LoomUI; import PlatformServices
import LoomCore
import LoomTools
import InputDataUI

public enum KeyboardShortcutsCatalog {
    public static let screenID = "settings.shortcuts"

    private static var source: LoomScreenSource {
        .bundled(id: screenID, bundle: .module)
    }

    public static func load() -> ShortcutCatalog? {
        (try? source.bundledDocument()).flatMap(catalog(in:))
    }

    public static func catalog(in document: Document) -> ShortcutCatalog? {
        ShortcutCatalog(plain: document.meta["shortcuts"]?.json)
    }

    #if DEBUG
    private static var observation: AnyObject?
    #endif

    public static func install() {
        let shortcuts = Shortcuts.shared
        shortcuts.catalogProvider = { load() }
        shortcuts.install(store: Shortcuts.Store(load: { DeviceSettings.keyboardShortcuts }, save: { DeviceSettings.keyboardShortcuts = $0 }))
        #if DEBUG
        observation = observe { shortcuts.setCatalog($0) }
        #endif
    }

    #if DEBUG
    public static func observe(_ apply: @escaping (ShortcutCatalog) -> Void) -> AnyObject {
        source.observeDevelopment { document in
            if let catalog = catalog(in: document) { apply(catalog) }
        }
    }
    #endif
}
