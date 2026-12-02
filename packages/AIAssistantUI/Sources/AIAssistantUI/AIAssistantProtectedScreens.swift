import Foundation
import TGUIKit
import InputDataUI

public enum AIAssistantProtectedScreens {
    public static let screenName = "AIAssistantUI.AIAssistantProtectedScreen"

    private static let controllers = NSHashTable<ViewController>.weakObjects()

    static func protect(_ controller: ViewController) {
        controllers.add(controller)
    }

    public static func contains(_ controller: ViewController) -> Bool {
        let id = (controller as? LoomScreenController)?.screenId ?? (controller as? LoomModalController)?.screen.screenId
        return controllers.contains(controller) || id == "ai.connect" || id == "ai.agent.instructions" || id == "ai.access" || id == "ai.agent.edit" || id == "ai.settings"
    }
}
