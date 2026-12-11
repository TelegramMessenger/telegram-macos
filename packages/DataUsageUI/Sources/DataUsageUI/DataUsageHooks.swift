import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatModeTypes

public struct DataUsageSpeechLanguageStatus {
    public let language: String
    public let bytes: Int64?
    public let selected: Bool
    public let installed: Bool
    public let downloading: Bool
    public let updating: Bool

    public init(language: String, bytes: Int64?, selected: Bool, installed: Bool, downloading: Bool, updating: Bool) {
        self.language = language
        self.bytes = bytes
        self.selected = selected
        self.installed = installed
        self.downloading = downloading
        self.updating = updating
    }
}

public struct DataUsageSpeechSettingsSnapshot {
    public let available: Bool
    public let autoDetect: Bool
    public let voiceOverride: Bool?
    public let languages: [DataUsageSpeechLanguageStatus]
    public let hasModels: Bool

    public init(available: Bool, autoDetect: Bool, voiceOverride: Bool?, languages: [DataUsageSpeechLanguageStatus], hasModels: Bool) {
        self.available = available
        self.autoDetect = autoDetect
        self.voiceOverride = voiceOverride
        self.languages = languages
        self.hasModels = hasModels
    }
}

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
    public let playOrToggleAudio: (any AccountContextProtocol, Message, TelegramMediaFile, String, String) -> Void
    public let speechSettings: (Account) -> Signal<DataUsageSpeechSettingsSnapshot, NoError>
    public let refreshSpeech: () -> Void
    public let setSpeechAutoDetect: (Bool) -> Void
    public let setSpeechVoice: (Bool, Account) -> Void
    public let setSpeechLanguage: (String, Bool) -> Void
    public let downloadSpeechModel: (String) -> Void
    public let deleteSpeechModels: () -> Void

    public init(playOrToggleAudio: @escaping (any AccountContextProtocol, Message, TelegramMediaFile, String, String) -> Void,
                speechSettings: @escaping (Account) -> Signal<DataUsageSpeechSettingsSnapshot, NoError>,
                refreshSpeech: @escaping () -> Void,
                setSpeechAutoDetect: @escaping (Bool) -> Void,
                setSpeechVoice: @escaping (Bool, Account) -> Void,
                setSpeechLanguage: @escaping (String, Bool) -> Void,
                downloadSpeechModel: @escaping (String) -> Void,
                deleteSpeechModels: @escaping () -> Void) {
        self.playOrToggleAudio = playOrToggleAudio
        self.speechSettings = speechSettings
        self.refreshSpeech = refreshSpeech
        self.setSpeechAutoDetect = setSpeechAutoDetect
        self.setSpeechVoice = setSpeechVoice
        self.setSpeechLanguage = setSpeechLanguage
        self.downloadSpeechModel = downloadSpeechModel
        self.deleteSpeechModels = deleteSpeechModels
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

    public static let placeholder = DataUsageHooks(
        playOrToggleAudio: { _, _, _, _, _ in },
        speechSettings: { _ in .complete() },
        refreshSpeech: {},
        setSpeechAutoDetect: { _ in },
        setSpeechVoice: { _, _ in },
        setSpeechLanguage: { _, _ in },
        downloadSpeechModel: { _ in },
        deleteSpeechModels: {}
    )
}
