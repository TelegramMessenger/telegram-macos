import Foundation
import LoomCore
import LoomUI
import PlatformServices

public enum WindowChrome {
    public static func install() {
        NavigationBarStyle.blurEnabled = { Platform.current.glass.blurEnabled }
        NavigationBarStyle.loadBundled = {
            guard let url = Bundle.module.url(forResource: "navigation.bar", withExtension: "loomb", subdirectory: "Loom"),
                  let data = try? Data(contentsOf: url), let document = try? Document(data: data, limits: .bundled) else {
                preconditionFailure("Missing bundled navigation.bar")
            }
            return document
        }
    }
}
