import Foundation
import LoomAppKit
import Postbox
import TelegramCore
import TelegramContext
import ChatModeTypes

public extension AppAction where Input == (TelegramMediaFile, ChatHistoryEntryId, InteractionContentViewProtocol?), Output == Void {
    static var dataUsageShowQuickLookPreview: Self { .init("dataUsage.showQuickLookPreview") }
}

public extension AppAction where Input == (PeerId, Bool, Int64), Output == Void {
    static var dataUsageOpenForum: Self { .init("dataUsage.openForum") }
}

public extension AppAction where Input == MessageId, Output == Void {
    static var dataUsageOpenMessage: Self { .init("dataUsage.openMessage") }
}

public extension AppAction where Input == (Message, InteractionContentViewProtocol?), Output == Void {
    static var dataUsageShowChatGallery: Self { .init("dataUsage.showChatGallery") }
}

public extension AppAction where Input == PeerId?, Output == Void {
    static var dataUsageClearWidgetStorage: Self { .init("dataUsage.clearWidgetStorage") }
}

public struct DataUsageHooks {
    public let playOrToggleAudio: (any AccountContextProtocol, Message, TelegramMediaFile, String, String) -> Void

    public init(playOrToggleAudio: @escaping (any AccountContextProtocol, Message, TelegramMediaFile, String, String) -> Void) {
        self.playOrToggleAudio = playOrToggleAudio
    }

    private static var _shared: DataUsageHooks?

    public static var shared: DataUsageHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("DataUsageHooks.install must be called before the data and storage screens are used")
        return .placeholder
    }

    public static func install(_ hooks: DataUsageHooks) {
        assert(Thread.isMainThread, "DataUsageHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = DataUsageHooks(playOrToggleAudio: { _, _, _, _, _ in })
}
