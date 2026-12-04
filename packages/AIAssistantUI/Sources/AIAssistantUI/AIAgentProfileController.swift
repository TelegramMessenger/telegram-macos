import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import LocalAgent

func AIAgentProfileController(context: any AccountContextProtocol, chats: AIAssistantChats, agent: LocalAgentCustomAgent, navigation: AIProfileNavigation, openGroup: @escaping (LocalAgentGroup) -> Void) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    let runtime = AIAgentProfileLoomLibrary.make(context: context, chats: chats, agent: agent, navigation: navigation, openGroup: openGroup)
    guard let screen = LoomScreens.make(.bundled(id: "ai.agent.profile", bundle: .module), environment: environment, account: context, libraries: runtime.libraries, layers: runtime.layers, images: runtime.images) as? LoomScreenController else {
        return nil
    }
    AIAssistantProtectedScreens.protect(screen)
    return screen
}

public func AIAgentProfileModal(context: any AccountContextProtocol, agent: LocalAgentCustomAgent) -> LoomModalController? {
    let chats = AIAssistantChats.shared(context: context)
    let navigation = AIProfileNavigation()
    guard let screen = AIAgentProfileController(context: context, chats: chats, agent: agent, navigation: navigation, openGroup: { [weak navigation] group in
        if let navigation, let screen = LoomScreens.controller(
            "ai.group.profile",
            context: context,
            native: ["chats": chats, "group": group, "navigation": navigation]
        ) as? LoomScreenController {
            navigation.push(screen)
        }
    }) else {
        return nil
    }
    return AIProfileNavigation.modal(screen, navigation: navigation)
}
