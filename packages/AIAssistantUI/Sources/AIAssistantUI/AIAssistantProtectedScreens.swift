import Foundation
import TGUIKit

public enum AIAssistantProtectedScreens {
    public static let screenName = "AIAssistantUI.AIAssistantProtectedScreen"

    private static let controllers = NSHashTable<ViewController>.weakObjects()

    static func protect(_ controller: ViewController) {
        controllers.add(controller)
    }

    public static func contains(_ controller: ViewController) -> Bool {
        return controllers.contains(controller)
    }
}
