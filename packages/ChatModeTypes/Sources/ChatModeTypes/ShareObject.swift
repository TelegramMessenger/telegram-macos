import Foundation
import TelegramUtils
import ChatInputText
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramContext

public final class ShareAdditionItem {
    public let peer: Peer, status: String?
    public init(peer: Peer, status: String?) {
        (self.peer, self.status) = (peer, status)
    }
}

public final class ShareAdditionItems {
    public let items: [ShareAdditionItem], topSeparator: String, bottomSeparator: String, selectable: Bool
    public init(items: [ShareAdditionItem], topSeparator: String, bottomSeparator: String, selectable: Bool = true) {
        (self.items, self.topSeparator, self.bottomSeparator, self.selectable) = (items, topSeparator, bottomSeparator, selectable)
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

public protocol ShareAutoDeletionPicker: AnyObject { var autoDeletionTimeout: Int32 { get } }

open class ShareObject {
    public let context: any AccountContextProtocol, additionTopItems: ShareAdditionItems?
    public let excludePeerIds: Set<PeerId>, defaultSelectedIds: Set<PeerId>, limit: Int?
    
    open var messagesCount: Int { 0 }
    
    public var withoutSound: Bool = false
    public var scheduleDate: Date? = nil, scheduleRepeatPeriod: Int32? = nil
    public var threadIds: [PeerId : Int64] = [:]
    
    public init(_ context:any AccountContextProtocol, excludePeerIds:Set<PeerId> = [], defaultSelectedIds: Set<PeerId> = [], additionTopItems:ShareAdditionItems? = nil, limit: Int? = nil) {
        (self.context, self.excludePeerIds, self.defaultSelectedIds, self.additionTopItems, self.limit) = (context, excludePeerIds, defaultSelectedIds, additionTopItems, limit)
    }
    
    open var multipleSelection: Bool { true }
    open var hasCaptionView: Bool { true }
    open var blockCaptionView: Bool { false }
    open var interactionOk: String { L.modal.ok }
    open var mutableSelection: Bool { true }
    open var hasInteraction: Bool { true }
    open var selectTopics: Bool { true }
    open var canSelectCommunity: Bool { false }
    open func attributes(_ peerId: PeerId, sendPaidMessageStars: StarsAmount?) -> [MessageAttribute] {
        var attributes:[MessageAttribute] = []
        if FastSettings.isChannelMessagesMuted(peerId, account: context.peerId) || withoutSound {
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
    
    open var searchPlaceholderKey: String { "ShareModal.Search.Placeholder" }
    open var alwaysEnableDone: Bool { false }
    open func perform(to peerIds:[PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars:[PeerId: StarsAmount] = [:]) -> Signal<Never, String> { .complete() }
    open func limitReached() {}
    open var successText: String { "Success!" }
    open var hasLink: Bool { false }
    open var hasFolders: Bool { true }
    open func shareLink() -> Signal<Bool, NoError> { .single(false) }
    
    open func possibilityPerformTo(_ peer:Peer) -> Bool { peer.canSendMessage(false) && !self.excludePeerIds.contains(peer.id) }
    open func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? { peer.id == context.peerId ? (multipleSelection ? nil : L.forward.toSavedMessages) : presence?.status }
    open var showsPresence: Bool { true }
}

open class ShareChatPicker: ShareObject {
    public override var hasFolders: Bool { false }
    public override var hasCaptionView: Bool { false }
    public override var blockCaptionView: Bool { true }
}
