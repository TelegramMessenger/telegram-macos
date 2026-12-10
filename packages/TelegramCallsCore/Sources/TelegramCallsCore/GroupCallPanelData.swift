import Foundation
import IdentifiedEquatable
import Postbox
import TelegramCore
import SwiftSignalKit
import Localization
import ColorPalette
import TelegramContext
import TelegramUtils
import AVFoundation
import SystemPermissions

public protocol GroupCallContextProtocol: AnyObject {
    var call: PresentationGroupCall { get }
}

public struct GroupCallPanelData : ValueEquatable {
    public let peerId: PeerId?
    public let info: GroupCallInfo?
    public let isChannel: Bool
    public let topParticipants: [GroupCallParticipantsContext.Participant]
    public let participantCount: Int
    public let activeSpeakers: Set<PeerId>
    public private(set) weak var groupCall: (any GroupCallContextProtocol)?
    public init(
        peerId: PeerId?,
        isChannel: Bool,
        info: GroupCallInfo?,
        topParticipants: [GroupCallParticipantsContext.Participant],
        participantCount: Int,
        activeSpeakers: Set<PeerId>,
        groupCall: (any GroupCallContextProtocol)?
    ) {
        self.peerId = peerId
        self.info = info
        self.isChannel = isChannel
        self.topParticipants = topParticipants
        self.participantCount = participantCount
        self.activeSpeakers = activeSpeakers
        self.groupCall = groupCall
    }
    
    public func isValueEqual(to rhs: GroupCallPanelData) -> Bool {
        if self.peerId != rhs.peerId {
            return false
        }
        if self.info != rhs.info {
            return false
        }
        if self.topParticipants != rhs.topParticipants {
            return false
        }
        if self.activeSpeakers != rhs.activeSpeakers {
            return false
        }
        if (self.groupCall != nil) != (rhs.groupCall != nil) {
            return false
        }
        if self.participantCount != rhs.participantCount {
            return false
        }
        if self.isChannel != rhs.isChannel {
            return false
        }
        return true
    }
}
