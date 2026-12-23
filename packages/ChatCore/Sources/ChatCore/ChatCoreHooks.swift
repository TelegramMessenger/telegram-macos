import ChatHistoryModel
import ChatModeTypes
import HostedRows
import Postbox
import SwiftSignalKit
import Foundation; import LoomCore; import PlatformServices
import LoomUI
import TelegramContext
import TelegramCore

public typealias ChatLoomHistoryMotion = LoomRowMotionPlan

public protocol ChatHistoryEntryRow: HostedRowItem {
    var entry: ChatHistoryEntry { get }
}

public protocol ChatHistorySeparatorEntryRow: ChatHistoryEntryRow {}

public protocol ChatHistoryServiceEntryRow: ChatHistoryEntryRow {}

public struct ChatCoreHooks {
    public static var inlineResults: (any AccountContextProtocol, PeerId, PeerId, String, String) -> Signal<ChatContextResultCollection?, NoError> = { _, _, _, _, _ in .complete() }
    public var openEditPostSuggestion: (ChatInteraction, ChatInterfaceState.ChannelSuggestPost) -> Void
    public var richTextOutgoingMedia: (InstantPage) -> [Media]
    public var reactionMenu: (Message, ChatHistoryEntry, ChatInteraction) -> Signal<PlatformWindow?, NoError>
    public var makeShortcutsPanel: ([ChatCustomActionChip], any AccountContextProtocol) -> PlatformWindow?
    public var onMonoforumThreadRemoved: (any AccountContextProtocol, PeerId, Int64?) -> Bool
    public var dismissVoiceTranscription: (AnyObject) -> Void
    public var isVoiceTranscriptionActive: (AnyObject) -> Bool
    public var confirmLockdownDestructiveAction: (any AccountContextProtocol, String, String, String) -> Signal<Bool, NoError>

    public init(
        openEditPostSuggestion: @escaping (ChatInteraction, ChatInterfaceState.ChannelSuggestPost) -> Void = { _, _ in },
        richTextOutgoingMedia: @escaping (InstantPage) -> [Media] = { _ in [] },
        reactionMenu: @escaping (Message, ChatHistoryEntry, ChatInteraction) -> Signal<PlatformWindow?, NoError> = { _, _, _ in .single(nil) },
        makeShortcutsPanel: @escaping ([ChatCustomActionChip], any AccountContextProtocol) -> PlatformWindow? = { _, _ in nil },
        onMonoforumThreadRemoved: @escaping (any AccountContextProtocol, PeerId, Int64?) -> Bool = { _, _, _ in false },
        dismissVoiceTranscription: @escaping (AnyObject) -> Void = { _ in },
        isVoiceTranscriptionActive: @escaping (AnyObject) -> Bool = { _ in false },
        confirmLockdownDestructiveAction: @escaping (any AccountContextProtocol, String, String, String) -> Signal<Bool, NoError> = { _, _, _, _ in .single(true) }
    ) {
        self.openEditPostSuggestion = openEditPostSuggestion; self.richTextOutgoingMedia = richTextOutgoingMedia
        self.reactionMenu = reactionMenu; self.makeShortcutsPanel = makeShortcutsPanel
        self.onMonoforumThreadRemoved = onMonoforumThreadRemoved
        self.dismissVoiceTranscription = dismissVoiceTranscription; self.isVoiceTranscriptionActive = isVoiceTranscriptionActive
        self.confirmLockdownDestructiveAction = confirmLockdownDestructiveAction
    }

    public static var shared = ChatCoreHooks()
}
