import AppAnalytics
import ChatModeTypes
import InputView
import InputDataUI; import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

public protocol ShareCommentAssistant: AnyObject {
    func showEmoji(in view: any LoomPageView, field: String, anchor: String)
    func updateMentions(state: ChatTextInputState, groupPeerIds: [EnginePeer.Id], in view: any LoomPageView, anchor: LoomPresentationHost)
    func clearMentions(in view: any LoomPageView, anchor: LoomPresentationHost, animated: Bool)
    func close()
}

public enum ShareUIHooks {
    public static var makeCommentAssistant: (any AccountContextProtocol, TelegramPresentationTheme?, AnalyticsContext, @escaping (String, [ChatTextInputAttribute]) -> Void) -> (any ShareCommentAssistant)? = { _, _, _, _ in nil }
    public static var openForumTopic: (Int64, EnginePeer.Id, any AccountContextProtocol, ChatInitialAction?, Bool, AnalyticsContext?) -> Signal<Bool, NoError> = { _, _, _, _, _, _ in .single(false) }
}
