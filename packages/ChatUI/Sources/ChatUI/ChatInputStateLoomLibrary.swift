import Cocoa
import TGUIKit
import TelegramContext
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram

enum ChatInputStateLoomLibrary {
    static func provider(_ provider: @escaping () -> ChatInputStateProvider?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputState])
        libraries.implementAction("chatInputState.action") { _, _ in
            guard let provider = provider(), let chatInteraction = provider.chatInteraction, let content = provider.content else { return }
            switch content {
            case let .action(_, action, _, _, _, _):
                action(chatInteraction)
            case let .frozen(action):
                action(chatInteraction)
            case let .setup(panel):
                panel.action()
            case .news:
                provider.newsActions?.addToNews()
            default:
                break
            }
        }
        libraries.implementAction("chatInputState.menu") { _, _ in
            guard let provider = provider(), provider.chatInteraction != nil, case .news? = provider.content, let screen = provider.screen else { return }
            ChatInputPanelAnchors.showMenu(provider.newsActions?.makeMenu(), screen: screen)
        }
        libraries.implementAction("chatInputState.link") { args, _ in
            guard let provider = provider(), let chatInteraction = provider.chatInteraction, case .block? = provider.content, args.first?.asString == "premium" else { return }
            premium(chatInteraction.interactionContext)
        }
        libraries.implementAction("chatInputState.addition") { args, _ in
            guard let provider = provider(), let chatInteraction = provider.chatInteraction, let content = provider.content else { return }
            switch content {
            case let .action(_, _, _, right, left, _):
                provider.addition(args.first?.asString, right: right, left: left, chatInteraction: chatInteraction)
            case let .news(_, right, left):
                provider.addition(args.first?.asString, right: right, left: left, chatInteraction: chatInteraction)
            default:
                break
            }
        }
        return libraries
    }

    static func legacy(_ view: @escaping () -> ChatInputStateView?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputState])
        libraries.implementAction("chatInputState.action") { _, _ in
            view()?.loomAction()
        }
        libraries.implementAction("chatInputState.menu") { _, _ in }
        libraries.implementAction("chatInputState.link") { args, _ in
            guard args.first?.asString == "premium", let context = view()?.loomPremiumContext else { return }
            premium(context)
        }
        libraries.implementAction("chatInputState.addition") { _, _ in }
        return libraries
    }

    private static func premium(_ context: any AccountContextProtocol) {
        AppActions.perform(.featureShowPremiumBoarding, context, (context.window, nil, false, nil, nil))
    }
}
