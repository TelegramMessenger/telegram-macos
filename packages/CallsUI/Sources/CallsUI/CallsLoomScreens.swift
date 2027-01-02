import Foundation
import CallVideoLayer
import FeatureNavigation
import InputDataUI
import TelegramUtils
import SwiftSignalKit
import TelegramCallsCore
import LoomCore
import LoomUI; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramTheme

public enum CallsLoomScreens {
    public static func register() {
        AppActions.register(.featureMakeGroupCallAvatarMenuItem) { GroupCallAvatarMenuItem($1._asPeer(), context: $0) }
        LoomNativeSlots.register("call.video") { (source: AnyObject) in
            if let pictures = source as? CallVideoPictures {
                let (video, slot) = PictureCallVideo.make(pictures), page = MetalVideoMakeView(slot)
                let player = PresentationCallVideoView(holder: slot, retained: page, view: page.platformView, setVideoContentMode: { video.setGravity(fills: $0 == .resizeAspectFill) },
                    setOnIsMirroredUpdated: { _ in }, setIsPaused: { video.isPaused = $0 }, renderToSize: { size, _ in slot.resize(to: size, curve: nil) })
                return LoomViewSlot(player.view, owner: player)
            }
            guard let source = source as? VideoSource else { return nil }
            let video = MetalVideoMakeVideo(videoSource: source), page = MetalVideoMakeView(video)
            let player = PresentationCallVideoView(holder: video, retained: page, view: page.platformView,
                setVideoContentMode: { video.setGravity(fills: $0 == .resizeAspectFill) }, setOnIsMirroredUpdated: { _ in },
                setIsPaused: { video.isPaused = $0 }, renderToSize: { size, animated in
                    video.resize(to: size, curve: animated ? LoomCurve(kind: .timing("easeOut"), duration: 0.3, delay: 0) : nil)
                })
            return LoomViewSlot(player.view, owner: player)
        }
        LoomScreenConfiguration.layerSources["callCamera"] = { element in
            let source = element.style.image
            guard source.hasPrefix("camera:") else { return nil }
            return DesktopCaptureCameraLayer(cameraID: String(source.dropFirst("camera:".count)), mirrored: true, startDelay: 0.2)
        }
    }
}

final class CallCaptionsControl: LoomScreenLibrary {
    private weak var session: PCallSession?
    private let subscription = MetaDisposable()

    init(session: PCallSession?) { self.session = session }

    func attach(_ screen: LoomScreenController) {
        guard let captions = session?.captions else { return }
        subscription.set((combineLatest(captions.isAvailable, captions.state) |> deliverOnMainQueue).start(next: { [weak screen] available, state in
            screen?.set("captions", .record(["available": .bool(available), "enabled": .bool(state.isEnabled)]))
        }))
        screen.onPublish = { [weak session] value in
            if case let .bool(enabled) = value { session?.setLiveCaptionsEnabled(enabled) }
        }
    }

    func close() { subscription.dispose() }
}

public func conferencePreview(context: any AccountContextProtocol, summary: GroupCallSummary, slug: String) -> LoomScreenModal? {
    let participants = summary.topParticipants.compactMap(\.peer)
    let records = participants.map { peer -> Value in
        var fields = LoomPeerRecord.name(peer)
        fields["id"] = .string(String(peer.id.toInt64()))
        return .record(fields)
    }
    return LoomScreens.modal("calls.joinconference", context: context, state: ["hasInviter": .bool(context.myPeer != nil), "participants": .list(records)], native: ["avatarPeers": participants.map { $0._asPeer() }], onResult: {
        if $0 == .bool(true) { _ = context.sharedContext.callHost.joinConference(context, summary.info, .link(slug: slug)).startStandalone() }
    })
}

public func selectGroupCallJoiner(context: any AccountContextProtocol, peerId: EnginePeer.Id, completion: @escaping (EnginePeer.Id, Date?, Bool) -> Void, canBeScheduled: Bool = false, waiting: ((Signal<Never, NoError>) -> Signal<Never, NoError>)? = nil) {
    let combined = combineLatest(queue: .mainQueue(), context.engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: peerId), context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)))
    let read = combined |> beforeNext { displayAsList, target in
        guard let peer = target else { return }
        if displayAsList.count > 1 || canBeScheduled {
            presentCallIdentities(context: context, peer: peer, identities: displayAsList, canBeScheduled: canBeScheduled, completion: completion)
        } else {
            completion(context.peerId, nil, false)
        }
    } |> ignoreValues
    _ = (waiting?(read) ?? pendingToast(read, for: context.window)).start()
}

private func presentCallIdentities(context: any AccountContextProtocol, peer: EnginePeer, identities: [FoundPeer], canBeScheduled: Bool, completion: @escaping (EnginePeer.Id, Date?, Bool) -> Void) {
    var state: [String: Value] = ["canBeScheduled": .bool(canBeScheduled), "isCreator": .bool(peer._asPeer().groupAccess.isCreator)]
    if let account = context.myPeer { state["data"] = GroupCallIdentity.records(identities, account: EnginePeer(account), chat: peer) }
    let modal = LoomScreens.modal("calls.displayas", context: context, state: state, native: ["peerId": peer.id, "selected": context.peerId, "avatarPeers": [context.myPeer].compactMap { $0 } + identities.map { $0.peer._asPeer() }], onResult: { value in
        guard case let .record(fields) = value, let raw = fields["peerId"].flatMap({ Int64($0.text) }) else { return }
        completion(EnginePeer.Id(raw), fields["scheduleDate"]?.asDouble.map { Date(timeIntervalSince1970: $0) }, false)
    })
    guard let modal else { return }
    modal.screen.onPublish = { [weak modal] value in
        let schedule = value.asDouble.map { Date(timeIntervalSince1970: $0) }
        let opened = LoomScreens.open("calls.rtmpstart", context: context, state: ["peerId": .int(Int(peer.id.toInt64()))], presentation: .modal, onResult: {
            if $0 == .bool(true) { completion(peer.id, schedule, true) }
        })
        modal?.screen.handle("rtmpOpened", [.bool(opened != nil)])
    }
    LoomScreens.present(modal, for: context.window)
}
