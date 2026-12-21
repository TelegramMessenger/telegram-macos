import Foundation
import InputDataUI
import TelegramUtils
import SwiftSignalKit
import TelegramCallsCore
import LoomCore
import LoomAppKit
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme

public enum CallsLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("calls.recent", bundle: .module, requiresAccount: true) { _, _ in
            LoomScreenConfiguration(configure: { ($0 as? LoomScreenHost)?.barHeight = 0 })
        }
        LoomScreenRegistry.register("calls.joinvoicechat", bundle: .module)
        LoomScreenRegistry.registerScreen("calls.joinconference", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let summary: GroupCallSummary = args.native("summary"), let slug = args.state["slug"]?.asString else { return nil }
            let participants = summary.topParticipants.compactMap(\.peer)
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
            avatars.update(participants.map { $0._asPeer() })
            let records = participants.map { peer -> Value in
                var fields = LoomPeerRecord.name(peer)
                fields["id"] = .string(String(peer.id.toInt64()))
                return .record(fields)
            }
            return LoomScreenConfiguration(state: ["hasInviter": .bool(context.myPeer != nil), "participants": .list(records)], images: avatars, onResult: {
                if $0 == .bool(true) { joinConference(context: context, info: summary.info, reference: .link(slug: slug)) }
            })
        }
        LoomScreenRegistry.registerScreen("calls.displayas", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let peer: Peer = args.native("peer"), let list: [FoundPeer] = args.native("list"),
                  let complete: (PeerId, Date?, Bool) -> Void = args.native("complete") else { return nil }
            let peerId = peer.id
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
            var state: [String: Value] = ["peerId": .string(String(peerId.toInt64())), "isCreator": .bool(peer.groupAccess.isCreator), "selected": .string(String(context.peerId.toInt64()))]
            if let account = context.myPeer {
                avatars.update([account] + list.map { $0.peer._asPeer() })
                state["data"] = GroupCallIdentity.records(list, account: account, chat: peer)
            }
            return LoomScreenConfiguration(state: state, images: avatars, onResult: { value in
                guard case let .record(fields) = value, let raw = fields["peerId"].flatMap({ Int64($0.text) }) else { return }
                complete(PeerId(raw), fields["scheduleDate"]?.asDouble.map { Date(timeIntervalSince1970: $0) }, false)
            }, configure: { content in
                guard let screen = (content as? LoomScreenModal)?.screen else { return }
                screen.onPublish = { [weak screen] value in
                    let schedule = value.asDouble.map { Date(timeIntervalSince1970: $0) }
                    let opened = LoomScreens.open("calls.rtmpstart", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .modal, onResult: {
                        if $0 == .bool(true) { complete(peerId, schedule, true) }
                    })
                    screen?.handle("rtmpOpened", [.bool(opened != nil)])
                }
            })
        }
        LoomScreenRegistry.register("calls.feedback", bundle: .module)
        LoomScreenRegistry.register("calls.rating", bundle: .module)
        LoomScreenRegistry.registerScreen("calls.groupinvitelink", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let call = arguments.native("call", as: EngineCreatedGroupCall.self) else { return nil }
            let presentation = arguments.native("presentation", as: TelegramPresentationTheme.self) ?? theme
            let conference = "\(call.callInfo.id):\(call.callInfo.accessHash)"
            return LoomScreenConfiguration(state: ["conference": .string(conference), "canRevoke": .bool(call.callInfo.isCreator)], presentation: presentation, configure: { controller in
                guard let screen = (controller as? LoomScreenModal)?.screen else { return }
                screen.onPublish = { [weak screen] value in
                    let window = (screen?.view.window as? Window) ?? context.window
                    guard let link = value.asString, !callActionBlockedByPasscodeLock(window) else { return }
                    LoomScreens.present("share.modal", context: context, state: ["link": .string(link)], native: ["presentation": presentation], window: window)
                }
            })
        }
        LoomScreenRegistry.registerScreen("calls.settings", bundle: .module) { _, arguments in
            let presentation = arguments.native("presentation", as: TelegramPresentationTheme.self)
            let session = arguments.native("captionSession", as: PCallSession.self)
            let subscription = MetaDisposable()
            return LoomScreenConfiguration(
                account: arguments.account ?? arguments.native("sharedContext", as: (any SharedAccountContextProtocol).self),
                layers: CallSettingsCameraLayer.make,
                presentation: presentation,
                meta: presentation == nil ? [:] : ["presentation": "modal"],
                onClose: { subscription.dispose() },
                configure: { [weak session] controller in
                    guard let captions = session?.captions,
                          let screen = (controller as? LoomScreenModal)?.screen ?? (controller as? LoomScreenController) else { return }
                    subscription.set((combineLatest(captions.isAvailable, captions.state) |> deliverOnMainQueue).start(next: { [weak screen] available, state in
                        screen?.set("captions", .record(["available": .bool(available), "enabled": .bool(state.isEnabled)]))
                    }))
                    screen.onPublish = { [weak session] value in
                        if case let .bool(enabled) = value { session?.setLiveCaptionsEnabled(enabled) }
                    }
                }
            )
        }
    }
}

public func joinConference(context: any AccountContextProtocol, info: GroupCallInfo, reference: InternalGroupCallReference) {
    _ = ((AppActions.perform(.callsRequestOrJoinConferenceCall, context, (info, reference)) ?? .single(.fail)) |> deliverOnMainQueue).startStandalone(next: { result in
        switch result {
        case let .samePeer(callContext), let .success(callContext): PhoneCallUIHooks.shared.applyGroupCallResult(context.sharedContext, callContext)
        case .fail: CallNotices.show("joinFailed", for: context.window)
        }
    })
}

public func selectGroupCallJoiner(context: any AccountContextProtocol, peerId: PeerId, completion: @escaping (PeerId, Date?, Bool) -> Void, canBeScheduled: Bool = false, waiting: ((Signal<Never, NoError>) -> Signal<Never, NoError>)? = nil) {
    let combined = combineLatest(queue: .mainQueue(), context.engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: peerId), context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)))
    let read = combined |> beforeNext { displayAsList, target in
        guard let peer = target?._asPeer() else { return }
        if displayAsList.count > 1 || canBeScheduled {
            LoomScreens.present("calls.displayas", context: context, state: ["canBeScheduled": .bool(canBeScheduled)], native: ["peer": peer, "list": displayAsList, "complete": completion])
        } else {
            completion(context.peerId, nil, false)
        }
    } |> ignoreValues
    _ = (waiting?(read) ?? pendingToast(read, for: context.window)).start()
}
