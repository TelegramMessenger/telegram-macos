import LoomAppKit
#if SHARE
import TelegramUtilsShare
#else
import TelegramUtils
import ChatListUI
import TelegramContext
import TelegramMedia
import LoomUI
#endif

func installTelegramUtilsHooks() {
    installTelegramContextHooks(.init(peerTitle: { $0.displayTitle }))
    #if SHARE
    TelegramUtilsHooks.install(.init(isLite: { _ in false }))
    #else
    let lite: (LiteModeKey) -> Bool = { appDelegate?.sharedApplicationContextValue?.sharedContext.isLite($0) ?? false }
    TelegramUtilsHooks.install(.init(isLite: lite, topicFile: ForumUI.makeIconFile, topicImage: makeTopicIcon, generalTopicImage: makeGeneralTopicIcon))
    #endif
}

#if !SHARE
extension SplitViewState {
    var loom: LoomSplitState { LoomSplitState(rawValue: rawValue) ?? .none }
}

extension LoomSplitState {
    var legacy: SplitViewState { SplitViewState(rawValue: rawValue) ?? .none }
}

#endif
