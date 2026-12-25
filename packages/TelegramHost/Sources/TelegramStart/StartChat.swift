import AppWiring
import Foundation
import ChatCore
import ChatHistoryModel
import ChatInputPanel
import ChatModeTypes
import ChatUI
import EntertainmentUI
import InAppSettings
import InputDataUI
import InstantPageRendering
import LoomUI
import MediaRecorder
import Postbox
import SceneEffects
import SwiftSignalKit
import TelegramCore
import TelegramMedia

enum StartChat {
    static func install(_ windows: ChatWindows<StartShared, StartContext>) {
        ChatInputUIHooks.install(ChatInputUIHooks(bindEntertainment: { EntertainmentPanel.binding($0.context.bindings.entertainment())?.update(with: $0) }, wallet: ChatInputWalletHooks(), highlightRichTextSyntax: { $3(nil) },
                                                  isEntertainmentSidebarAvailable: { StartContext.panes(in: $0)?.offersEmoji == true },
                                                  updateEntertainmentSidebar: { StartContext.current?.panes?.focusEmoji(FastSettings.sidebarShown, animated: $0) },
                                                  isEntertainmentSidebarVisible: { StartContext.panes(in: $0)?.showsEmoji == true }))
        installEntertainment { _, _, _, _, _ in }
        SceneEffectsHooks.install(.placeholder)
        ChatNavigationHooks.install(AppHooks.navigation)
        ChatHistoryModelHooks.installChat()
        MediaRecorderHooks.installChat()
        var chat = AppHooks.chat
        chat.updateForumSidebarPane = { [weak windows] context, owner, page, open in
            if context.isExternal { windows?.setForumSidebar(context: context, owner: owner, controller: page, open: open) } else { StartContext.current?.panes?.setTopics(owner: owner, page: page, open: open) }
        }
        ChatUIHooks.install(chat)
        InstantPageRenderHooks.install(InstantPageRenderHooks(renderMath: { _, _, _, _, _ in nil }))
        ChatLoomScreens.register()
    }
}
