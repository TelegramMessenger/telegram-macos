import CallEngine
import CallParts
import Foundation
import InAppSettings
import LoomCore
import LoomUI
import MediaPlayerCore
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class PresentationCallVideoView {
    public let holder: AnyObject
    private let retained: AnyObject?
    public let view: LoomHost
    public let setVideoContentMode: (VideoGravity) -> Void
    public let setOnIsMirroredUpdated: (((Bool) -> Void)?) -> Void
    public let setIsPaused: (Bool) -> Void
    public let renderToSize: (CGSize, Bool) -> Void

    public init(holder: AnyObject, retained: AnyObject? = nil, view: LoomHost, setVideoContentMode: @escaping (VideoGravity) -> Void,
                setOnIsMirroredUpdated: @escaping (((Bool) -> Void)?) -> Void, setIsPaused: @escaping (Bool) -> Void,
                renderToSize: @escaping (CGSize, Bool) -> Void) {
        (self.holder, self.retained, self.view) = (holder, retained, view)
        (self.setVideoContentMode, self.setOnIsMirroredUpdated, self.setIsPaused, self.renderToSize) = (setVideoContentMode, setOnIsMirroredUpdated, setIsPaused, renderToSize)
    }
}

public final class PresentationGroupCall: GroupCallSession {
    public let accountContext: any AccountContextProtocol
    public var sharedContext: any SharedAccountContextProtocol { accountContext.sharedContext }
    var upgradedConferenceCall: PCallSession?

    public init(accountContext context: any AccountContextProtocol, initialCall: (description: EngineGroupCallDescription, reference: InternalGroupCallReference)?, internalId: CallSessionInternalId, peerId: EnginePeer.Id?, isChannel: Bool, invite: String?,
                joinAsPeerId: EnginePeer.Id?, initialInfo: GroupCallInfo?, isStream: Bool, streamPeerId: EnginePeer.Id?, keyPair: TelegramKeyPair?, conferenceSourceId: CallSessionInternalId?, isConference: Bool, initialOutput: GroupCallInitialOutput, isLiveStream: Bool) {
        accountContext = context
        let devices = context.sharedContext.callHost.devicesContext
        let streamPlayer = CallsCoreHooks.shared.streamPlayer
        super.init(platform: GroupCallPlatform(
            engine: context.engine, configuration: { context.appConfiguration },
            devices: { (devices.currentMicroId, devices.currentOutputId) }, deviceChanges: devices.updater() |> map { ($0.input, $0.output) },
            isNoiseSuppressed: voiceCallSettings(context.sharedContext.accountManager) |> map(\.noiseSuppression),
            channelAdmins: { peerId in
                Signal { subscriber in
                    context.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: { members in
                        subscriber.putNext(Set(members.list.filter { $0.participant.adminInfo?.rights.rights.contains(.canManageCalls) == true }.map(\.peer.id)))
                    }).0
                }
            },
            joinFailed: { CallsCoreHooks.shared.notice(context.hostWindow, "groupJoinFailed", [$0], { _ in }) },
            endFailed: { CallsCoreHooks.shared.notice(context.hostWindow, "createFailed", [], { _ in }) },
            makePlayer: streamPlayer.map { type in { GroupCallStreamPlayer(account: context.account, playerType: type, rejoin: $0) } }
        ), initialCall: initialCall, internalId: internalId, peerId: peerId, isChannel: isChannel, invite: invite, joinAsPeerId: joinAsPeerId, initialInfo: initialInfo, isStream: isStream, streamPeerId: streamPeerId, keyPair: keyPair,
                   conferenceSourceId: conferenceSourceId, isConference: isConference, initialOutput: initialOutput, isLiveStream: isLiveStream)
    }

    public override func setSuspendVideoChannelRequests(_ value: Bool) {
        if CallVideoTuning.isOptimized { super.setSuspendVideoChannelRequests(value) }
    }

    private final class SharedVideoSource {
        weak var value: AnyObject?
        weak var context: GroupCallMedia?
        init(_ value: AnyObject, context: GroupCallMedia) {
            self.value = value
            self.context = context
        }
    }
    private var sharedVideoSources: [String: SharedVideoSource] = [:]
    
    private func sharedVideoSource(context: GroupCallMedia, endpointId: String, videoMode: GroupCallVideoMode) -> AnyObject? {
        self.sharedVideoSources = self.sharedVideoSources.filter { $0.value.value != nil && $0.value.context != nil }
        let key = "\(videoMode)-\(endpointId)"
        if CallVideoTuning.isOptimized, let current = self.sharedVideoSources[key], current.context === context, let value = current.value {
            return value
        }
        guard let source = CallsCoreHooks.shared.makeVideoSource(context.video(endpointId: endpointId)) else {
            return nil
        }
        self.sharedVideoSources[key] = SharedVideoSource(source, context: context)
        return source
    }
    
    public func makeVideoView(endpointId: String, videoMode: GroupCallVideoMode) -> PresentationCallVideoView? {
        if endpointId == "unified", let streamPlayer = self.streamPlayer as? GroupCallStreamPlayer { return streamPlayer.makeVideoView() }
        let context = videoMode == .video ? self.genericCallContext : self.screencastCallContext
        return context.flatMap { self.sharedVideoSource(context: $0, endpointId: endpointId, videoMode: videoMode) }.flatMap { LoomNativeSlots.slot("call.video", $0)?.owner as? PresentationCallVideoView }
    }
}
