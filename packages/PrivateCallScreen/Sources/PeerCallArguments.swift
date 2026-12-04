import Foundation
import TelegramCore
import Postbox
import AppKit
import SwiftSignalKit
import TGUIKit
import CallVideoLayer
import InputDataUI

internal final class Arguments {
    let toggleSecretKey: () -> Void
    let openSettings: () -> Void
    let addMembers: () -> Void
    var loomEnvironment: () -> LoomUIEnvironment? = { nil }
    var loomParticipantAvatars: (any PeerCallParticipantAvatars)?
    var loomCallAvatar: (any PeerCallAvatarImages)?
    var swapVideo: (Bool) -> Void = { _ in }
    init(toggleSecretKey: @escaping () -> Void, openSettings: @escaping () -> Void, addMembers: @escaping () -> Void) {
        self.toggleSecretKey = toggleSecretKey
        self.openSettings = openSettings
        self.addMembers = addMembers
    }
}

public final class PeerCallArguments {
    let peerId: PeerId
    let engine: TelegramEngine
    let toggleMute: () -> Void
    let toggleCamera: (ExternalPeerCallState) -> Void
    let toggleScreencast: (ExternalPeerCallState) -> Void
    let endcall: (ExternalPeerCallState) -> Void
    let recall: () -> Void
    let acceptcall: () -> Void
    let video: (Bool) -> VideoSource?
    let nativeVideo: (Bool, @escaping (CallVideoView?) -> Void) -> Void
    let audioLevel: () -> Signal<Float, NoError>
    let openSettings: (Window) -> Void
    let upgradeToConference: (Window) -> Void
    public var loomEnvironment: LoomUIEnvironment?
    public var loomParticipantAvatars: (any PeerCallParticipantAvatars)?
    public init(engine: TelegramEngine, peerId: PeerId, toggleMute: @escaping () -> Void, toggleCamera: @escaping (ExternalPeerCallState) -> Void, toggleScreencast: @escaping (ExternalPeerCallState) -> Void, endcall: @escaping (ExternalPeerCallState) -> Void, recall: @escaping () -> Void, acceptcall: @escaping () -> Void, video: @escaping (Bool) -> VideoSource?, nativeVideo: @escaping (Bool, @escaping (CallVideoView?) -> Void) -> Void, audioLevel: @escaping () -> Signal<Float, NoError>, openSettings: @escaping (Window) -> Void, upgradeToConference: @escaping (Window) -> Void) {
        self.engine = engine
        self.peerId = peerId
        self.toggleMute = toggleMute
        self.toggleCamera = toggleCamera
        self.toggleScreencast = toggleScreencast
        self.endcall = endcall
        self.recall = recall
        self.acceptcall = acceptcall
        self.video = video
        self.nativeVideo = nativeVideo
        self.audioLevel = audioLevel
        self.openSettings = openSettings
        self.upgradeToConference = upgradeToConference
    }
}
