import Foundation
import InputDataUI

public enum AIAssistantProtectedScreens {
    public static let screenName = "AIAssistantUI.AIAssistantProtectedScreen"

    private static let controllers = NSHashTable<AnyObject>.weakObjects()

    static func protect(_ controller: LoomPresentable) {
        controllers.add(controller)
    }

    public static func contains(_ controller: LoomPresentable) -> Bool {
        let id = (controller as? LoomScreenController)?.screenId ?? (controller as? LoomScreenModal)?.screen.screenId
        return controllers.contains(controller) || id == "ai.connect" || id == "ai.agent.instructions" || id == "ai.access" || id == "ai.access.agent" || id == "ai.agent.edit" || id == "ai.settings"
    }
}
