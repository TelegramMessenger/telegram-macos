import AppWiring
import LoomUI
import ImageDecodeXPC
import TelegramContext
import Foundation
import WalletUI
import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import CallsUI
import ChatUI
import TelegramCoreBackend
import ChatHistoryModel
import ChatListUI
import WebAppUI
import WidgetSandbox
import InputDataUI
import LoomCore
import HTMLBubbles
import TelegramCallsCore
import StarsUI
import FeatureScreensUI
import ChatExportUI
import EntertainmentUI
import GalleryUI
import InputView
import TelegramMedia
import GroupCallScreenUI

extension WidgetRequestFailure: @retroactive WalletWidgetFailure {}

extension WalletCall {
    var checked: WalletWidgetCall {
        switch self {
        case let .sendTransaction(transaction, data): return (method, data, transaction.json)
        case let .signData(signature, data): return (method, data, signature.json)
        }
    }
}

func installChatUIHooks() {
    ChatNavigationHooks.install(makeChatNavigationHooks())
    var hooks = AppHooks.chat
    hooks.showSingleStory = { StoryModalController.ShowSingleStory(context: $0.concrete, storyId: $1, initialId: $2, emptyCallback: $3, analyticsContext: $4, waiting: ambientInlineWait($0.window)) }
    hooks.updateForumSidebarPane = { context, owner, controller, open in
        if context.isExternal {
            appDelegate?.supportAccountContextValue?.chats.setForumSidebar(context: context.concrete, owner: owner, controller: controller, open: open)
            return
        }
        appDelegate?.enumerateApplicationContexts { applicationContext in
            if applicationContext.context.window === context.window {
                applicationContext.panes.setTopics(owner: owner, page: controller, open: open)
            }
        }
    }
    ChatUIHooks.install(hooks)
}

private func makeChatNavigationHooks() -> ChatNavigationHooks {
    var hooks = AppHooks.navigation
    hooks.widgetWalletAvailable = { context in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return false }
        return widgetWalletAvailable(context)
    }
    HTMLWidgetWallet.open = { context, message, call, complete in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { complete(.failure(.notAllowed)); return }
        openWidgetWallet(context: context, message: message, call: call.checked) { complete($0.map(WidgetRequestAnswer.init(result:))) }
    }
    return hooks
}
