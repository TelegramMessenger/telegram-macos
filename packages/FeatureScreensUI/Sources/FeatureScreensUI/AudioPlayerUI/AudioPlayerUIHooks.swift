import Postbox
import TelegramContext
import TelegramMedia

public struct AudioPlayerUIHooks {
    public var gotoMessage: (any AccountContextProtocol, Message) -> Void = { _, _ in }
    public var endInlinePlayer: ((any AccountContextProtocol)?, Bool) -> Void = { _, _ in }
    public var getAudioPlayer: (any AccountContextProtocol) -> APController? = { _ in nil }
    public var focusSearch: (any AccountContextProtocol, String) -> Void = { _, _ in }
    public init() {}

    public private(set) static var shared = AudioPlayerUIHooks()
    public static func install(_ hooks: AudioPlayerUIHooks) { shared = hooks }
}
