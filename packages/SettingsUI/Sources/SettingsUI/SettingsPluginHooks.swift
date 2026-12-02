import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext

public enum SettingsPluginHooks {
    public static var open: ((any AccountContextProtocol) -> Void)?
    public static var showsInSettings = true

    public static func controller(context: any AccountContextProtocol, bundle: Bundle, id: String = "plugin.settings",
                                  state: [String: Value], images: LoomImageSource?, onClose: @escaping () -> Void) -> LoomScreenController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        return LoomScreens.make(.bundled(id: id, bundle: bundle), environment: environment, account: context,
                                state: state, images: images, onClose: onClose) as? LoomScreenController
    }
}
