import AppWiring
import Foundation
import ChatCore
import ChatInputPanel
import ChatModeTypes
import ChatUI
import EntertainmentUI
import InAppSettings
import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia

enum StartChat {
    static func install(_ windows: ChatWindows<StartShared, StartContext>) {
        ChatInputUIHooks.install(ChatInputUIHooks(bindEntertainment: { EntertainmentPanel.binding($0.context.bindings.entertainment())?.update(with: $0) }, wallet: ChatInputWalletHooks(), highlightRichTextSyntax: { $3(nil) },
                                                  isEntertainmentSidebarAvailable: { StartContext.panes(in: $0)?.offersEmoji == true },
                                                  updateEntertainmentSidebar: { StartContext.current?.panes?.focusEmoji(FastSettings.sidebarShown, animated: $0) },
                                                  isEntertainmentSidebarVisible: { StartContext.panes(in: $0)?.showsEmoji == true }))
        installEntertainment()
        ChatNavigationHooks.install(AppHooks.navigation)
        AppHooks.installMediaRecorder()
        var chat = AppHooks.chat
        chat.updateForumSidebarPane = { [weak windows] context, owner, page, open in
            if context.isExternal { windows?.setForumSidebar(context: context, owner: owner, controller: page, open: open) } else { StartContext.current?.panes?.setTopics(owner: owner, page: page, open: open) }
        }
        ChatUIHooks.install(chat)
        AppHooks.installProfile(StartContext.self)
        ChatLoomScreens.register()
    }
}
