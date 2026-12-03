import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatModeTypes
import AudioPlayerCore

public protocol StorageUsageChatInteraction: AnyObject {

}

public extension AppAction where Input == (CacheStorageSettings.PeerStorageCategory, [StorageCacheException], ([PeerId]) -> Signal<Never, NoError>), Output == ModalViewController? {
    static var dataUsageMakeAddExceptionModal: Self { .init("dataUsage.makeAddExceptionModal") }
}

public extension AppAction where Input == (TelegramMediaFile, ChatHistoryEntryId, InteractionContentViewProtocol?), Output == Void {
    static var dataUsageShowQuickLookPreview: Self { .init("dataUsage.showQuickLookPreview") }
}

public extension AppAction where Input == (PeerId, Bool, Int64), Output == Void {
    static var dataUsageOpenForum: Self { .init("dataUsage.openForum") }
}

public extension AppAction where Input == (ChatLocation, MessageId), Output == ViewController {
    static var dataUsageMakeChatAdditionController: Self { .init("dataUsage.makeChatAdditionController") }
}

public extension AppAction where Input == (Message, InteractionContentViewProtocol?), Output == Void {
    static var dataUsageShowChatGallery: Self { .init("dataUsage.showChatGallery") }
}

public extension AppAction where Input == PeerId?, Output == Void {
    static var dataUsageClearWidgetStorage: Self { .init("dataUsage.clearWidgetStorage") }
}

public struct DataUsageHooks {
    public let getAudioPlayer: (any AccountContextProtocol) -> APController?
    public let showInlineAudioPlayer: (APController, any AccountContextProtocol) -> Void

    public init(getAudioPlayer: @escaping (any AccountContextProtocol) -> APController?,
                showInlineAudioPlayer: @escaping (APController, any AccountContextProtocol) -> Void) {
        self.getAudioPlayer = getAudioPlayer
        self.showInlineAudioPlayer = showInlineAudioPlayer
    }

    private static var _shared: DataUsageHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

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

    public static let placeholder = DataUsageHooks(getAudioPlayer: { _ in
        nil
    }, showInlineAudioPlayer: { _, _ in
    })
}
