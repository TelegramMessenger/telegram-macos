import Foundation
import TelegramUtils
import ChatInputText
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramContext

public final class ShareAdditionItem {
    public let peer: Peer
    public let status: String?
    public init(peer: Peer, status: String?) {
        self.peer = peer
        self.status = status
    }
}

public final class ShareAdditionItems {
    public let items: [ShareAdditionItem]
    public let topSeparator: String
    public let bottomSeparator: String
    public let selectable: Bool
    public init(items: [ShareAdditionItem], topSeparator: String, bottomSeparator: String, selectable: Bool = true) {
        self.items = items
        self.topSeparator = topSeparator
        self.bottomSeparator = bottomSeparator
        self.selectable = selectable
    }
}

public enum ShareRequest {
    case messages(Message, group: [Message], copied: (() -> Void)?)
    case forward([Message], lookup: ([MessageId], Bool) -> Signal<[Message], NoError>)
    case reply(Message, EngineMessageReplySubject, reset: () -> Void)
    case story(Media, StoryId, hasLink: Bool, repost: () -> Void)
    case recipients(([PeerId]) -> Void)
    case chat(ReplyMarkupButtonAction.PeerTypes, (PeerId) -> Void)
    case topic([String], (PeerId, Int64?) -> Void)
}

open class ShareObject {
    
    public let additionTopItems:ShareAdditionItems?
    public let context: any AccountContextProtocol
    public let emptyPerformOnClose: Bool
    public let excludePeerIds: Set<PeerId>
    public let defaultSelectedIds:Set<PeerId>
    public let limit: Int?
    
    open var messagesCount: Int {
        return 0
    }
    
    public var withoutSound: Bool = false
    public var scheduleDate: Date? = nil
    public var scheduleRepeatPeriod: Int32? = nil
    
    public var threadIds: [PeerId : Int64] = [:]
    
    public init(_ context:any AccountContextProtocol, emptyPerformOnClose: Bool = false, excludePeerIds:Set<PeerId> = [], defaultSelectedIds: Set<PeerId> = [], additionTopItems:ShareAdditionItems? = nil, limit: Int? = nil) {
        self.limit = limit
        self.context = context
        self.emptyPerformOnClose = emptyPerformOnClose
        self.excludePeerIds = excludePeerIds
        self.additionTopItems = additionTopItems
        self.defaultSelectedIds = defaultSelectedIds
    }
    
    open var multipleSelection: Bool {
        return true
    }
    open var hasCaptionView: Bool {
        return true
    }
    open var blockCaptionView: Bool {
        return false
    }
    open var interactionOk: String {
        return L.modal.ok
    }
    open var mutableSelection: Bool {
        return true
    }
    open var hasInteraction: Bool {
        return true
    }
    open var selectTopics: Bool {
        return true
    }
    open var canSelectCommunity: Bool {
        return false
    }
    
    open func attributes(_ peerId: PeerId, sendPaidMessageStars: StarsAmount?) -> [MessageAttribute] {
        var attributes:[MessageAttribute] = []
        if FastSettings.isChannelMessagesMuted(peerId) || withoutSound {
            attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
        }
        if let date = scheduleDate {
            attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: scheduleRepeatPeriod))
        }
        if let sendPaidMessageStars = sendPaidMessageStars, peerId != context.peerId {
            attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
        }
        
        return attributes
    }
    
    open var searchPlaceholderKey: String {
        return "ShareModal.Search.Placeholder"
    }

    open var alwaysEnableDone: Bool {
        return false
    }
    
    open func perform(to peerIds:[PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars:[PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return .complete()
    }
    open func limitReached() {
        
    }
    
    open var successText: String {
        return "Success!"
    }
    
    open var hasLink: Bool {
        return false
    }
    open var hasFolders: Bool {
        return true
    }
    
    open func shareLink() {
        
    }
    
    open func possibilityPerformTo(_ peer:Peer) -> Bool {
        return peer.canSendMessage(false) && !self.excludePeerIds.contains(peer.id)
    }
    open func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? {
        return peer.id == context.peerId ? (multipleSelection ? nil : L.forward.toSavedMessages) : presence?.status
    }
    open var showsPresence: Bool { true }
}
