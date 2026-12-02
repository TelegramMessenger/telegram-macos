import InputDataUI
import LoomCore
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

func StoryStreamStarMessageController(context: any AccountContextProtocol, story: StoryContentItem, currentValue: Int64?, minValue: Int64?, text: String, entities: [MessageTextEntity], presentation: TelegramPresentationTheme, callback: @escaping (Int64) -> Void) -> ModalViewController? {
    storyStarMessageModal(context: context, storyPeer: story.peer, currentValue: currentValue, minValue: minValue, text: text, entities: entities, presentation: presentation, callback: callback)
}

func storyStarMessageModal(context: any AccountContextProtocol, storyPeer: EnginePeer?, currentValue: Int64?, minValue: Int64?, text: String, entities: [MessageTextEntity], presentation: TelegramPresentationTheme, callback: @escaping (Int64) -> Void) -> ModalViewController? {
    guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) ?? (context as? LoomUIContextProviding)?.loomUI, let config = StoryStarMessageLoomLibrary.make(context: context, storyPeer: storyPeer, currentValue: currentValue, minValue: minValue, text: text, entities: entities, presentation: presentation, callback: callback) else { return nil }
    return LoomScreens.make(.bundled(id: "stories.live.starmessage", bundle: .module), environment: environment, account: context,
                            state: config.state, libraries: config.libraries, layers: config.layers, images: config.images,
                            hostTextRegistry: config.hostTextRegistry, buttonTheme: config.buttonTheme, presentation: presentation) as? ModalViewController
}
