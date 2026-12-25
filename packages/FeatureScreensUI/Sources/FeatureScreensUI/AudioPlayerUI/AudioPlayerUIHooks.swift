import TelegramContext

public struct AudioPlayerUIHooks {
    public var focusSearch: (any AccountContextProtocol, String) -> Void = { _, _ in }
    public init() {}

    public private(set) static var shared = AudioPlayerUIHooks()
    public static func install(_ hooks: AudioPlayerUIHooks) { shared = hooks }
}
