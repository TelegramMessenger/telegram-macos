import ChatHistoryModel
import ChatModeTypes
import HostedRows
import Postbox
import SwiftSignalKit
import Foundation; import LoomCore; import PlatformServices
import LoomUI
import TelegramContext

public typealias ChatLoomHistoryMotion = LoomRowMotionPlan

public protocol ChatHistoryEntryRow: HostedRowItem {
    var entry: ChatHistoryEntry { get }
}

public protocol ChatHistorySeparatorEntryRow: ChatHistoryEntryRow {}

public protocol ChatHistoryServiceEntryRow: ChatHistoryEntryRow {}

public protocol ChatVoiceDictation: AnyObject {
    var isActive: Bool { get }
    func dismiss(animated: Bool, keepsRecording: Bool)
}

public struct ChatCoreHooks {
    public static var reactionMenu: (Message, ChatHistoryEntry, ChatInteraction) -> Signal<PlatformWindow?, NoError> = { _, _, _ in .single(nil) }
    public static var makeShortcutsPanel: ([ChatCustomActionChip], any AccountContextProtocol) -> PlatformWindow? = { _, _ in nil }
}
