import InputDataUI

public enum AIAssistantProtectedScreens {
    public static let screenName = "AIAssistantUI.AIAssistantProtectedScreen"

    private static let screens: Set = ["ai.connect", "ai.agent.instructions", "ai.access", "ai.access.agent", "ai.agent.edit", "ai.settings", "ai.dictator"]

    public static func contains(_ controller: LoomPresentable) -> Bool {
        let page = (controller as? LoomScreenController)?.screenId
        return page == "ai.agent.profile" || (page ?? (controller as? LoomScreenModal)?.screen.screenId).map(screens.contains) == true
    }
}
