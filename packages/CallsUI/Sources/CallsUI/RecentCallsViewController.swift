import Foundation; import PlatformServices
import TelegramCore
import SwiftSignalKit
import InputDataUI
import LoomCore; import TelegramEngineBackend
import TelegramCallsCore
import TelegramContext
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

enum CallHistory {
    static func entry(_ message: EngineMessage, messages: [EngineMessage], peer: EnginePeer, id: String, messageIds: [String]) -> Value {
        let rawPeer = peer._asPeer()
        let action: Value = switch (message.media.first as? TelegramMediaAction)?.action {
        case let .phoneCall(_, reason, _, _):
            .record(["kind": "phone", "discardReason": .optionalInt(reason.map(\.rawValue))])
        case let .conferenceCall(info):
            .record([
                "kind": "conference",
                "duration": .optionalInt(info.duration),
                "isMissed": .bool(info.flags.contains(.isMissed)),
            ])
        default:
            .null
        }
        let first = messages.first
        let last = messages.last ?? message
        var firstDuration: Int32?
        if case let .phoneCall(_, _, duration, _)? = (first?.media.first as? TelegramMediaAction)?.action {
            firstDuration = duration
        }
        return .record([
            "id": .string(id),
            "peerId": .peerKey(peer.id),
            "messageIds": .list(messageIds.map(Value.string)),
            "peer": .record(LoomPeerRecord.name(peer)),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "action": action,
            "first": first.map { .record(["incoming": .bool($0.flags.contains(.Incoming)), "duration": .optionalInt(firstDuration)]) } ?? .null,
            "last": .record(["incoming": .bool(last.flags.contains(.Incoming)), "timestamp": .int(Int(last.timestamp))]),
            "isVerified": .bool(rawPeer.isVerified),
            "isScam": .bool(rawPeer.isScam),
            "isFake": .bool(rawPeer.isFake),
            "isPremium": .bool(rawPeer.isPremium),
            "hasEmojiStatus": .bool(rawPeer.emojiStatus != nil),
            "hasVerificationIcon": .bool(rawPeer.verificationIconFileId != nil),
        ])
    }
}

public func showNewCallModal(context: any AccountContextProtocol) {
    let window = context.window
    let limit = context.appConfiguration.getGeneralValue("conference_call_size_limit", orElse: 10)
    let createLink: () -> Void = { [weak window] in
        LoomModals.closeAll(in: window)
        _ = pendingToast(context.engine.calls.createConferenceCall(), for: context.window).startStandalone(next: { groupCall in
            if let environment = InputDataUIHooks.loomEnvironment(theme),
               let controller = LoomScreens.controller("calls.groupinvitelink", environment: environment, account: context, state: ["link": .string(groupCall.link), "shareMode": .bool(false)], native: ["conference": "\(groupCall.callInfo.id):\(groupCall.callInfo.accessHash)", "canRevoke": groupCall.callInfo.isCreator, "presentation": theme]) as? LoomScreenModal {
                controller.screen.onPublish = { [weak controller] value in
                    let window = controller?.window ?? context.window
                    guard value.asString != nil, !callActionBlockedByPasscodeLock(context.sharedContext.lockState, window) else { return }
                    LoomScreens.present("share.modal", context: context, state: ["link": value], window: window)
                }
                LoomScreens.present(controller, for: context.window)
            }
        }, error: { _ in CallNotices.show("createFailed", for: context.window) })
    }
    let signal = LoomPeerPicker.present(window: window, context: context, title: "", source: .contacts(topAction: ("newCallLink", createLink)), limit: limit, purpose: "newCall")
        |> castError(CreateConferenceCallError.self)
        |> mapToSignal { peerIds -> Signal<(GroupCallInfo, [EnginePeer.Id]), CreateConferenceCallError> in
            pendingToast(context.engine.calls.createConferenceCall(), for: context.window) |> map { ($0.callInfo, peerIds) } |> deliverOnMainQueue
        }
    _ = signal.startStandalone(next: { info, peerIds in
        _ = context.sharedContext.callHost.joinConference(context, info, .id(id: info.id, accessHash: info.accessHash)).startStandalone(next: { callContext in
            peerIds.forEach { _ = callContext.call.invitePeer($0, isVideo: false) }
        })
    }, error: { [weak window] error in
        if let window, case .generic = error { CallNotices.show("createFailed", for: window) }
    })
}
