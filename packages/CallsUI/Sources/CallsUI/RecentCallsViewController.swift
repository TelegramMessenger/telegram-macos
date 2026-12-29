import Foundation; import LoomUI; import PlatformServices
import TelegramCore
import SwiftSignalKit
import InputDataUI
import LoomCore
import TelegramCallsCore
import TelegramContext
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

enum CallHistory {
    static func entry(_ message: EngineMessage, messages: [EngineMessage], peer: EnginePeer, id: String, messageIds: [String]) -> Value {
        let rawPeer = peer._asPeer()
        let action: Value
        switch (message.media.first as? TelegramMediaAction)?.action {
        case let .phoneCall(_, reason, _, _):
            action = .record(["kind": .string("phone"), "discardReason": reason.map { .int(Int($0.rawValue)) } ?? .null])
        case let .conferenceCall(info):
            action = .record([
                "kind": .string("conference"),
                "duration": info.duration.map { .int(Int($0)) } ?? .null,
                "isMissed": .bool(info.flags.contains(.isMissed)),
            ])
        default:
            action = .null
        }
        var firstPhoneDuration: Int32?
        if case let .phoneCall(_, _, duration, _)? = (messages.first?.media.first as? TelegramMediaAction)?.action { firstPhoneDuration = duration }
        return .record([
            "id": .string(id),
            "peerId": .string(String(peer.id.toInt64())),
            "messageIds": .list(messageIds.map(Value.string)),
            "title": .string(rawPeer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "incoming": .bool(message.flags.contains(.Incoming)),
            "action": action,
            "firstIncoming": messages.first.map { .bool($0.flags.contains(.Incoming)) } ?? .null,
            "firstPhoneDuration": firstPhoneDuration.map { .int(Int($0)) } ?? .null,
            "timestamp": .int(Int((messages.last ?? message).timestamp)),
            "peerName": .string(rawPeer.compactDisplayTitle),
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
            context.engine.calls.createConferenceCall() |> map { ($0.callInfo, peerIds) } |> deliverOnMainQueue
        }
    _ = signal.startStandalone(next: { info, peerIds in
        _ = context.sharedContext.callHost.joinConference(context, info, .id(id: info.id, accessHash: info.accessHash)).startStandalone(next: { callContext in
            peerIds.forEach { _ = callContext.call.invitePeer($0, isVideo: false) }
        })
    }, error: { [weak window] error in
        if let window, case .generic = error { CallNotices.show("createFailed", for: window) }
    })
}
