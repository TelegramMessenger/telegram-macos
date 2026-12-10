import Cocoa
import Foundation
import IdentifiedEquatable
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramCallsCore
import TelegramContext
import TelegramTheme
import Localization
import TgVoipWebrtc
import InputView

public enum GroupCallUIController {
    public final class UIData {
        public let call: PresentationGroupCall
        public let peerMemberContextsManager: PeerChannelMemberCategoriesContextsManager
        public init(call: PresentationGroupCall, peerMemberContextsManager: PeerChannelMemberCategoriesContextsManager) {
            self.call = call
            self.peerMemberContextsManager = peerMemberContextsManager
        }
    }
}

public final class GroupCallsConfig {
    public let videoLimit: Int
    public init(_ config: AppConfiguration) {
        if let data = config.data, let value = data["groupcall_video_participants_max"] as? Double {
            self.videoLimit = Int(value)
        } else {
            videoLimit = 30
        }
    }
}

public final class GroupCallUIArguments {
    public let shareSource: (VideoSourceMacMode, Bool) -> Void
    public let cancelShareScreencast: () -> Void
    public let cancelShareVideo: () -> Void
    public init(
        shareSource: @escaping (VideoSourceMacMode, Bool) -> Void,
        cancelShareScreencast: @escaping () -> Void,
        cancelShareVideo: @escaping () -> Void
    ) {
        self.shareSource = shareSource
        self.cancelShareVideo = cancelShareVideo
        self.cancelShareScreencast = cancelShareScreencast
    }
}

public struct PeerGroupCallData: ValueEquatable, ValueComparable {
    public struct ActiveVideo: Hashable {
        public let endpoint: String
        public let index: Int
        public func hash(into hasher: inout Hasher) {
            hasher.combine(self.endpoint)
            hasher.combine(self.index)
        }
    }

    public let peer: Peer
    public let state: GroupCallParticipantsContext.Participant?
    public let isSpeaking: Bool
    public let inviteState: PresentationGroupCallInvitedPeer?
    public let unsyncVolume: Int32?
    public let accountPeerId: PeerId
    public let accountAbout: String?
    public let canManageCall: Bool
    public let hideWantsToSpeak: Bool
    public let activityTimestamp: Int
    public let firstTimestamp: Int32
    public let videoMode: Bool
    public let isVertical: Bool
    public let hasVideo: Bool
    public let activeVideos: Set<ActiveVideo>
    public let adminIds: Set<PeerId>
    public let isFullscreen: Bool

    public let videoEndpointId: String?
    public let presentationEndpointId: String?

    public var isRaisedHand: Bool {
        return self.state?.hasRaiseHand == true
    }

    public var wantsToSpeak: Bool {
        return isRaisedHand && !hideWantsToSpeak
    }

    public var videoEndpoint: String? {
        return activeVideos.first(where: { $0.endpoint == videoEndpointId })?.endpoint
    }

    public var presentationEndpoint: String? {
        return activeVideos.first(where: { $0.endpoint == presentationEndpointId })?.endpoint
    }

    public var about: String? {
        let about: String?
        if self.peer.id == accountPeerId {
            about = accountAbout
        } else {
            about = self.state?.about
        }
        if let about = about, about.isEmpty {
            return nil
        } else {
            return about
        }
    }

    public func isVideoPaused(_ endpointId: String?) -> Bool {
        if self.state?.videoDescription?.endpointId == endpointId {
            return self.state?.videoDescription?.isPaused == true
        }
        if self.state?.presentationDescription?.endpointId == endpointId {
            return self.state?.presentationDescription?.isPaused == true
        }
        return false
    }

    public func videoStatus(_ mode: VideoSourceMacMode) -> String {
        var string: String = L.voiceChat.statusListening
        switch mode {
        case .video:
            string = self.status.0
            if string == self.about {
                string = L.voiceChat.statusListening
            }
        case .screencast:
            string = L.voiceChat.statusScreensharing
        }
        return string
    }

    public var status: (String, NSColor) {
        var string: String = L.peer.statusRecently
        var color: NSColor = GroupCallTheme.grayStatusColor
        if let state = state {
            if wantsToSpeak, let _ = state.muteState {
                string = L.voiceChat.statusWantsSpeak
                color = GroupCallTheme.blueStatusColor
            } else if let muteState = state.muteState, muteState.mutedByYou {
                string = muteState.mutedByYou ? L.voiceChat.statusMutedForYou : L.voiceChat.statusMuted
                color = GroupCallTheme.speakLockedColor
            } else if isSpeaking, state.muteState == nil {
                string = L.voiceChat.statusSpeaking
                color = GroupCallTheme.greenStatusColor
            } else {
                if let about = about {
                    string = about
                    color = GroupCallTheme.grayStatusColor
                } else {
                    string = L.voiceChat.statusListening
                    color = GroupCallTheme.grayStatusColor
                }
            }
        } else if peer.id == accountPeerId {
            if let about = about {
                string = about
                color = GroupCallTheme.grayStatusColor.withAlphaComponent(0.6)
            } else {
                string = L.voiceChat.statusConnecting.lowercased()
                color = GroupCallTheme.grayStatusColor.withAlphaComponent(0.6)
            }
        } else if let inviteState {
            switch inviteState.state {
            case .requesting:
                string = L.voiceChat.statusInvited
            case .ringing:
                string = L.voiceChat.statusCalling
            case .connecting:
                string = L.voiceChat.statusConnecting
            case .none:
                string = L.voiceChat.statusInvited
            }
        }
        return (string, color)
    }

    public func isValueEqual(to rhs: PeerGroupCallData) -> Bool {
        let lhs = self
        if !lhs.peer.isEqual(rhs.peer) { return false }
        if lhs.activityTimestamp != rhs.activityTimestamp { return false }
        if lhs.state != rhs.state { return false }
        if lhs.isSpeaking != rhs.isSpeaking { return false }
        if lhs.inviteState != rhs.inviteState { return false }
        if lhs.unsyncVolume != rhs.unsyncVolume { return false }
        if lhs.firstTimestamp != rhs.firstTimestamp { return false }
        if lhs.accountPeerId != rhs.accountPeerId { return false }
        if lhs.accountAbout != rhs.accountAbout { return false }
        if lhs.hideWantsToSpeak != rhs.hideWantsToSpeak { return false }
        if lhs.videoMode != rhs.videoMode { return false }
        if lhs.isVertical != rhs.isVertical { return false }
        if lhs.hasVideo != rhs.hasVideo { return false }
        if lhs.activeVideos != rhs.activeVideos { return false }
        if lhs.adminIds != rhs.adminIds { return false }
        if lhs.videoEndpointId != rhs.videoEndpointId { return false }
        if lhs.presentationEndpointId != rhs.presentationEndpointId { return false }
        if lhs.isFullscreen != rhs.isFullscreen { return false }
        return true
    }

    public func isValueLess(than rhs: PeerGroupCallData) -> Bool {
        let lhs = self
        if lhs.activityTimestamp != rhs.activityTimestamp {
            return lhs.activityTimestamp > rhs.activityTimestamp
        }
        return lhs.firstTimestamp > rhs.firstTimestamp
    }
}
