import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import LocalAgent

public func AIChatProfileModal(context: any AccountContextProtocol, conversation: AIAssistantConversation) -> LoomModalController? {
    let navigation = AIProfileNavigation()
    guard let screen = LoomScreens.controller(
        "ai.chat.profile",
        context: context,
        native: [
            "chats": AIAssistantChats.shared(context: context),
            "conversation": conversation,
            "navigation": navigation,
        ]
    ) as? LoomScreenController else {
        return nil
    }
    return AIProfileNavigation.modal(screen, navigation: navigation)
}

public func AIGroupProfileModal(context: any AccountContextProtocol, group: LocalAgentGroup) -> LoomModalController? {
    let navigation = AIProfileNavigation()
    guard let screen = LoomScreens.controller(
        "ai.group.profile",
        context: context,
        native: [
            "chats": AIAssistantChats.shared(context: context),
            "group": group,
            "navigation": navigation,
        ]
    ) as? LoomScreenController else {
        return nil
    }
    return AIProfileNavigation.modal(screen, navigation: navigation)
}
