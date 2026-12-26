import Foundation; import LoomUI; import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import InputDataUI
import LoomCore
import TelegramCallsCore
import TelegramContext
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

public enum CallHistory {
    private static func extendedMedia(of message: Message) -> Media? {
        if let invoice = message.media.first as? TelegramMediaInvoice, case let .full(media) = invoice.extendedMedia { return media }
        return message.media.first
    }

    public static func entry(_ message: Message, messages: [Message], peer: Peer, id: String, messageIds: [String]) -> Value {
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
        let firstPhoneDuration: Int32?
        if let first = messages.first, let action = extendedMedia(of: first) as? TelegramMediaAction, case let .phoneCall(_, _, duration, _) = action.action {
            firstPhoneDuration = duration
        } else {
            firstPhoneDuration = nil
        }
        return .record([
            "id": .string(id),
            "peerId": .string(String(peer.id.toInt64())),
            "messageIds": .list(messageIds.map(Value.string)),
            "title": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "incoming": .bool(message.flags.contains(.Incoming)),
            "action": action,
            "firstIncoming": messages.first.map { .bool($0.flags.contains(.Incoming)) } ?? .null,
            "firstPhoneDuration": firstPhoneDuration.map { .int(Int($0)) } ?? .null,
            "timestamp": .int(Int((messages.last ?? message).timestamp)),
            "peerName": .string(peer.compactDisplayTitle),
            "isVerified": .bool(peer.isVerified),
            "isScam": .bool(peer.isScam),
            "isFake": .bool(peer.isFake),
            "isPremium": .bool(peer.isPremium),
            "hasEmojiStatus": .bool(peer.emojiStatus != nil),
            "hasVerificationIcon": .bool(peer.verificationIconFileId != nil),
        ])
    }

    public static func redial(context: any AccountContextProtocol, peerId: PeerId, messageId: MessageId, conference: GroupCallInfo?) -> Signal<Void, String> {
        if let conference {
            return context.sharedContext.callHost.joinConference(context, conference, .message(id: messageId)) |> take(1) |> map { _ in } |> castError(String.self)
        }
        return phoneCall(context: context, peerId: peerId) |> deliverOnMainQueue |> map { applyUIPCallResult(context, $0) } |> castError(String.self)
    }
}

public func showNewCallModal(context: any AccountContextProtocol, create: @escaping () -> Signal<EngineCreatedGroupCall, CreateConferenceCallError>) {
    let window = context.window
    let limit = context.appConfiguration.getGeneralValue("conference_call_size_limit", orElse: 10)
    let createLink: () -> Void = { [weak window] in
        LoomModals.closeAll(in: window)
        _ = pendingToast(create(), for: context.window).startStandalone(next: { groupCall in
            if let environment = InputDataUIHooks.shared.loomEnvironment(theme),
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
    let signal = LoomPeerPicker.present(window: window, context: context, title: "", source: .contacts(topAction: PeerPickerTopAction(title: L.recentCalls.newCallLink, color: theme.colors.accent, icon: theme.icons[.group_invite_via_link], callback: createLink)), limit: limit, purpose: "newCall")
        |> castError(CreateConferenceCallError.self)
        |> mapToSignal { peerIds -> Signal<(GroupCallInfo, [PeerId]), CreateConferenceCallError> in
            create() |> map { ($0.callInfo, peerIds) } |> deliverOnMainQueue
        }
    _ = signal.startStandalone(next: { info, peerIds in
        _ = context.sharedContext.callHost.joinConference(context, info, .id(id: info.id, accessHash: info.accessHash)).startStandalone(next: { callContext in
            peerIds.forEach { _ = callContext.call.invitePeer($0, isVideo: false) }
        })
    }, error: { [weak window] error in
        if let window, case .generic = error { CallNotices.show("createFailed", for: window) }
    })
}
