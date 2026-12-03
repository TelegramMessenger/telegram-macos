import Cocoa
import TGUIKit
import TelegramContext
import AppAnalytics
import InputDataUI

public func ShortcutListController(context: any AccountContextProtocol) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let controller = try? LoomScreenController(.bundled(id: "settings.shortcuts", bundle: .module), environment: environment, titleKey: "ShortcutsController.Title") else {
        return nil
    }
    controller.analyticsScreen = .settingsShortcuts
    return controller
}
