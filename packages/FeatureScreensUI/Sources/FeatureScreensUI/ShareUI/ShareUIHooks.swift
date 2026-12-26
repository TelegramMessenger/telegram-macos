import AppAnalytics
import ChatModeTypes
import Foundation
import LoomCore
import InputView
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public protocol ShareAutoDeletionPicker: AnyObject { var autoDeletionTimeout: Int32 { get } }

public protocol ShareObjectPrefill: AnyObject {
    var initialComment: String { get }
    var previewImage: LoomPixelImage? { get }
}

public protocol ShareCommentAssistant: AnyObject {
    var emojiController: LoomScreenHost? { get }
    func updateMentions(state: ChatTextInputState, groupPeers: [Peer], in view: LoomView, anchor: LoomPresentationHost)
    func clearMentions(in view: LoomView, anchor: LoomPresentationHost, animated: Bool)
    func close()
}

public enum ShareUIHooks {
    public static var makeCommentAssistant: (any AccountContextProtocol, TelegramPresentationTheme?, AnalyticsContext, @escaping (String, String?) -> Void, @escaping (String, [ChatTextInputAttribute]) -> Void) -> (any ShareCommentAssistant)? = { _, _, _, _, _ in nil }
    public static var openForumTopic: (Int64, PeerId, any AccountContextProtocol, ChatInitialAction?, Bool, AnalyticsContext?) -> Signal<Bool, NoError> = { _, _, _, _, _, _ in .single(false) }
}
