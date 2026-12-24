import Foundation
import Postbox
import TelegramCore
import TelegramContext
import TelegramUtils
import InAppSettings
import ChatInputText

public struct ChatInputContextQueryTypes: OptionSet {
    public var rawValue: Int32
    public init() { self.rawValue = 0 }
    public init(rawValue: Int32) { self.rawValue = rawValue }

    public static let swapEmoji = Self(rawValue: 1 << 7)
}

public struct ChatHistoryModelHooks {
    public let showAboutCocoonModal: (any AccountContextProtocol) -> Void
    public let getChatInterfaceTempState: ((any AccountContextProtocol)?, PeerId?, Int64?) -> ChatInterfaceTempState?
    public let textInputStateContextQueryRange: (ChatTextInputState, Bool) -> (Range<String.Index>, ChatInputContextQueryTypes, Range<String.Index>?)?
    public let replaceEmojis: (String, [NSRange]) -> [(range: NSRange, emoji: String)]
    public let interactiveDiceEmojis: (AppConfiguration) -> [String]
    public let filterVisibleMessages: (Account, [Message]) -> [Message]
    public let expiredStoryMonochromeFile: () -> TelegramMediaFile?
    public let lockdownGeneration: () -> Int
    public let effectiveAutoplayMedia: (AutoplayMediaPreferences?) -> AutoplayMediaPreferences?
    public let isDownloable: (AutomaticMediaDownloadSettings, Message) -> Bool
    public let toast: (String, any AccountContextProtocol) -> Void

    public init(
        showAboutCocoonModal: @escaping (any AccountContextProtocol) -> Void = { _ in },
        getChatInterfaceTempState: @escaping ((any AccountContextProtocol)?, PeerId?, Int64?) -> ChatInterfaceTempState? = { _, _, _ in nil },
        textInputStateContextQueryRange: @escaping (ChatTextInputState, Bool) -> (Range<String.Index>, ChatInputContextQueryTypes, Range<String.Index>?)? = { _, _ in nil },
        replaceEmojis: @escaping (String, [NSRange]) -> [(range: NSRange, emoji: String)] = { _, _ in [] },
        interactiveDiceEmojis: @escaping (AppConfiguration) -> [String] = { _ in [] },
        filterVisibleMessages: @escaping (Account, [Message]) -> [Message] = { _, messages in messages },
        expiredStoryMonochromeFile: @escaping () -> TelegramMediaFile? = { nil },
        lockdownGeneration: @escaping () -> Int = { 0 },
        effectiveAutoplayMedia: @escaping (AutoplayMediaPreferences?) -> AutoplayMediaPreferences? = { $0 },
        isDownloable: @escaping (AutomaticMediaDownloadSettings, Message) -> Bool = { _, _ in false },
        toast: @escaping (String, any AccountContextProtocol) -> Void = { _, _ in }
    ) {
        self.showAboutCocoonModal = showAboutCocoonModal; self.getChatInterfaceTempState = getChatInterfaceTempState
        self.textInputStateContextQueryRange = textInputStateContextQueryRange
        self.replaceEmojis = replaceEmojis; self.interactiveDiceEmojis = interactiveDiceEmojis
        self.filterVisibleMessages = filterVisibleMessages; self.expiredStoryMonochromeFile = expiredStoryMonochromeFile
        self.lockdownGeneration = lockdownGeneration; self.effectiveAutoplayMedia = effectiveAutoplayMedia; self.isDownloable = isDownloable; self.toast = toast
    }

    private static var _shared: ChatHistoryModelHooks?
    public static let placeholder = ChatHistoryModelHooks()

    public static var shared: ChatHistoryModelHooks {
        if let value = _shared { return value }
        assertionFailure("ChatHistoryModelHooks.install must be called before the chat interface model is used")
        return .placeholder
    }

    public static func install(_ hooks: ChatHistoryModelHooks) {
        assert(Thread.isMainThread, "ChatHistoryModelHooks.install must be called on the main thread")
        _shared = hooks
    }
}
