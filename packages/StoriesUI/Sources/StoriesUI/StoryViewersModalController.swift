import AppAnalytics
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

func StoryViewersModalController<Context: AccountContextProtocol>(context: Context, list: EngineStoryViewListContext, peerId: PeerId, isChannel: Bool, story: EngineStoryItem, presentation: TelegramPresentationTheme, callback: @escaping (PeerId) -> Void, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
    guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
    let screen = StoryViewersLoomLibrary.make(context: context, list: list, peerId: peerId, isChannel: isChannel, story: story, presentation: presentation, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "stories.viewers", bundle: .module), environment: environment, account: context,
                            libraries: screen.libraries, layers: screen.layers, images: screen.images, modal: screen.modal, onResult: { value in
        if let peerId = value.asString.flatMap(Int64.init) { callback(PeerId(peerId)) }
    }) as? ModalViewController
}

final class StoryViewersLoomModalController: LoomModalController {
    override func becomeFirstResponder() -> Bool? { false }
}
