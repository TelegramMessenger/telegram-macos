import Postbox
import TelegramContext
import TelegramMedia

public struct AudioPlayerUIHooks {
    public var gotoMessage: (any AccountContextProtocol, Message) -> Void = { _, _ in }
    public var endInlinePlayer: ((any AccountContextProtocol)?, Bool) -> Void = { _, _ in }
    public var getAudioPlayer: (any AccountContextProtocol) -> APController? = { _ in nil }
    public var showInlinePlayer: (APController, any AccountContextProtocol) -> Void = { _, _ in }
    public var focusSearch: (any AccountContextProtocol, String) -> Void = { _, _ in }
    public init() {}

    public func playOrToggle(_ message: Message, _ context: any AccountContextProtocol, make: () -> APController) -> APController? {
        if let player = getAudioPlayer(context), player.currentSong?.entry.isEqual(to: message) == true {
            _ = player.playOrPause()
            return nil
        }
        let player = make()
        showInlinePlayer(player, context)
        return player
    }

    public private(set) static var shared = AudioPlayerUIHooks()
    public static func install(_ hooks: AudioPlayerUIHooks) { shared = hooks }
}
