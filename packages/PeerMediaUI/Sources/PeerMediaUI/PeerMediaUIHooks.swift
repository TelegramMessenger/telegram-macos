import Cocoa
import TelegramContext
import AudioPlayerCore

public struct PeerMediaUIHooks {
    public let getAudioPlayer: (any AccountContextProtocol) -> APController?
    public let showInlineAudioPlayer: (APController, any AccountContextProtocol) -> Void

    public init(getAudioPlayer: @escaping (any AccountContextProtocol) -> APController?,
                showInlineAudioPlayer: @escaping (APController, any AccountContextProtocol) -> Void) {
        self.getAudioPlayer = getAudioPlayer
        self.showInlineAudioPlayer = showInlineAudioPlayer
    }

    private static var _shared: PeerMediaUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: PeerMediaUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("PeerMediaUIHooks.install must be called before shared media screens are used")
        return .placeholder
    }

    public static func install(_ hooks: PeerMediaUIHooks) {
        assert(Thread.isMainThread, "PeerMediaUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = PeerMediaUIHooks(getAudioPlayer: { _ in
        nil
    }, showInlineAudioPlayer: { _, _ in
    })
}
