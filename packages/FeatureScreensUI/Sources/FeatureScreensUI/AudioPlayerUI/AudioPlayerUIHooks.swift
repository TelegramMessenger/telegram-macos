import Foundation
import LoomAppKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramMedia

public struct AudioPlayerUIHooks {
    public let gotoMessage: (any AccountContextProtocol, Message) -> Void
    public let endInlinePlayer: ((any AccountContextProtocol)?, Bool) -> Void
    public let getAudioPlayer: (any AccountContextProtocol) -> APController?
    public let focusSearch: (any AccountContextProtocol, String) -> Void
    public init(gotoMessage: @escaping (any AccountContextProtocol, Message) -> Void,
                endInlinePlayer: @escaping ((any AccountContextProtocol)?, Bool) -> Void,
                getAudioPlayer: @escaping (any AccountContextProtocol) -> APController?,
                focusSearch: @escaping (any AccountContextProtocol, String) -> Void) {
        (self.gotoMessage, self.endInlinePlayer, self.getAudioPlayer, self.focusSearch) = (gotoMessage, endInlinePlayer, getAudioPlayer, focusSearch)
    }

    private static var _shared: AudioPlayerUIHooks?
    public static var shared: AudioPlayerUIHooks {
        if let value = _shared { return value }
        assertionFailure("AudioPlayerUIHooks.install must be called before the inline audio player is used")
        return .placeholder
    }

    public static func install(_ hooks: AudioPlayerUIHooks) {
        assert(Thread.isMainThread, "AudioPlayerUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = AudioPlayerUIHooks(gotoMessage: { _, _ in }, endInlinePlayer: { _, _ in }, getAudioPlayer: { _ in nil }, focusSearch: { _, _ in })
}
