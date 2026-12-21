import TelegramCore
import Postbox
import SwiftSignalKit
import LoomAppKit
import CallVideoLayer
import InputDataUI

internal final class Arguments {
    let openSettings: () -> Void
    let addMembers: (String) -> Void
    var loomEnvironment: () -> LoomUIEnvironment? = { nil }
    var loomCallAvatar: (any PeerCallAvatarImages)?
    var performAction: (PeerCallActionType) -> Void = { _ in }
    var setCamera: (Bool) -> Void = { _ in }
    var openCameraSettings: () -> Void = {}
    init(openSettings: @escaping () -> Void, addMembers: @escaping (String) -> Void) {
        self.openSettings = openSettings
        self.addMembers = addMembers
    }
}

public final class PeerCallArguments {
    let peerId: PeerId
    let engine: TelegramEngine
    let toggleMute: () -> Void
    let setCamera: (Bool) -> Void
    let openCameraSettings: () -> Void
    let toggleScreencast: () -> Void
    let endcall: (ExternalPeerCallState) -> Void
    let recall: () -> Void
    let acceptcall: () -> Void
    let video: (Bool) -> VideoSource?
    let nativeVideo: (Bool, @escaping (CallVideo?) -> Void) -> Void
    let audioLevel: () -> Signal<Float, NoError>
    let openSettings: (Window) -> Void
    let upgradeToConference: (Window, String) -> Void
    public var loomEnvironment: LoomUIEnvironment?
    public init(engine: TelegramEngine, peerId: PeerId, toggleMute: @escaping () -> Void, setCamera: @escaping (Bool) -> Void, openCameraSettings: @escaping () -> Void, toggleScreencast: @escaping () -> Void, endcall: @escaping (ExternalPeerCallState) -> Void, recall: @escaping () -> Void, acceptcall: @escaping () -> Void, video: @escaping (Bool) -> VideoSource?, nativeVideo: @escaping (Bool, @escaping (CallVideo?) -> Void) -> Void, audioLevel: @escaping () -> Signal<Float, NoError>, openSettings: @escaping (Window) -> Void, upgradeToConference: @escaping (Window, String) -> Void) {
        self.engine = engine
        self.peerId = peerId
        self.toggleMute = toggleMute
        self.setCamera = setCamera
        self.openCameraSettings = openCameraSettings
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
