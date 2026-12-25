import FeatureNavigation
import LoomUI
import ChatUI
import LockdownDialogs
import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext
import ChatHistoryModel
import ChatModeTypes
import ChatListUI
import DataUsageUI
import InputDataUI
import TelegramCoreBackend
import SettingsUI
import StarsUI
import TelegramMedia
import TelegramUtils

extension AccountContextBindings {
    var mainViewController: MainShellSession? {
        return MainShellSession.binding(mainController())
    }
    var entertainmentViewController: LoomScreenHost {
        return entertainment() as! LoomScreenHost
    }
}

extension AccountContext {
    func presentOutOfMemoryWarning(freeSpace: UInt64) {
        showOutOfMemoryWarning(freeSpace: freeSpace, context: self)
    }

    func navigateToThread(_ threadId: MessageId, fromId: MessageId) {
        let signal = fetchAndPreloadReplyThreadInfo(context: self, subject: .channelPost(threadId))
        _ = withLoomSpinner(signal |> take(1), progress: LoomSpinnerBinding.current, window: window).start(next: { [weak self] result in
            self?.pushReplyThread(result, fromId: fromId)
        })
    }

    func pushReplyThread(_ result: ThreadInfo, fromId: MessageId) {
        let mode: ReplyThreadMode = result.isChannelPost ? .comments(origin: fromId) : .replies(origin: fromId)
        LoomScreens.open("chat.screen", context: self, native: ["location": ChatLocation.thread(result.message), "mode": ChatMode.thread(mode: mode), "focus": ChatFocusTarget(messageId: fromId) as Any, "holder": result.contextHolder as Any], presentation: .push)
    }
}
