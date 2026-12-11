import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import AudioPlayerCore

public enum AudioPlayerHistoryUpdate {
    case loading
    case history(earlierId: MessageIndex?, laterId: MessageIndex?, messages: [Message])
}

public struct AudioPlayerUIHooks {
    public let gotoMessage: (any AccountContextProtocol, Message) -> Void
    public let showChatPlayerList: (InlineAudioPlayerView, APChatMusicController, any AccountContextProtocol, Message, Window) -> Void
    public let showProfilePlayerList: (InlineAudioPlayerView, APProfileSavedController, any AccountContextProtocol, FileMediaReference, Window) -> Void
    public let endInlinePlayer: ((any AccountContextProtocol)?, Bool) -> Void
    public let getAudioPlayer: (any AccountContextProtocol) -> APController?
    public let focusSearch: (any AccountContextProtocol, String) -> Void
    public var enqueueMedia: (TelegramMediaFile, any AccountContextProtocol, PeerId) -> Void = { _, _, _ in }
    public var musicHistoryView: (any AccountContextProtocol, PeerId, MessageIndex, Int, TableSavingSide, ChatLocationInput?) -> Signal<AudioPlayerHistoryUpdate, NoError> = { _, _, _, _, _, _ in .complete() }

    public init(gotoMessage: @escaping (any AccountContextProtocol, Message) -> Void,
                showChatPlayerList: @escaping (InlineAudioPlayerView, APChatMusicController, any AccountContextProtocol, Message, Window) -> Void,
                showProfilePlayerList: @escaping (InlineAudioPlayerView, APProfileSavedController, any AccountContextProtocol, FileMediaReference, Window) -> Void,
                endInlinePlayer: @escaping ((any AccountContextProtocol)?, Bool) -> Void,
                getAudioPlayer: @escaping (any AccountContextProtocol) -> APController?,
                focusSearch: @escaping (any AccountContextProtocol, String) -> Void) {
        self.gotoMessage = gotoMessage
        self.showChatPlayerList = showChatPlayerList
        self.showProfilePlayerList = showProfilePlayerList
        self.endInlinePlayer = endInlinePlayer
        self.getAudioPlayer = getAudioPlayer
        self.focusSearch = focusSearch
    }

    private static var _shared: AudioPlayerUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: AudioPlayerUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("AudioPlayerUIHooks.install must be called before the inline audio player is used")
        return .placeholder
    }

    public static func install(_ hooks: AudioPlayerUIHooks) {
        assert(Thread.isMainThread, "AudioPlayerUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = AudioPlayerUIHooks(gotoMessage: { _, _ in
    }, showChatPlayerList: { _, _, _, _, _ in
    }, showProfilePlayerList: { _, _, _, _, _ in
    }, endInlinePlayer: { _, _ in
    }, getAudioPlayer: { _ in
        nil
    }, focusSearch: { _, _ in
    })
}
