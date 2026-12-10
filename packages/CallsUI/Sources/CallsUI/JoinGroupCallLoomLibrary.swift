import AppKit
import BasicAlerts
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

enum JoinGroupCallLoomLibrary {
    static func make(context: any AccountContextProtocol, summary: GroupCallSummary, reference: InternalGroupCallReference) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.calls])
        libraries.implementAction("calls.joinConference") { _, _ in
            join(context: context, info: summary.info, reference: reference)
        }
        return libraries
    }

    static func join(context: any AccountContextProtocol, info: GroupCallInfo, reference: InternalGroupCallReference) {
        let signal = (AppActions.perform(.callsRequestOrJoinConferenceCall, context, (info, reference)) ?? .single(.fail)) |> deliverOnMainQueue
        _ = signal.startStandalone(next: { result in
            switch result {
            case let .samePeer(callContext), let .success(callContext):
                GroupCallUIHooks.shared.applyGroupCallResult(context.sharedContext, callContext)
            case .fail:
                alert(for: context.window, info: L.error.anError)
            }
        })
    }

    static func state(context: any AccountContextProtocol, participants: [EnginePeer]) -> [String: Value] {
        [
            "hasInviter": .bool(context.myPeer != nil),
            "names": .list(participants.map { .string($0._asPeer().compactDisplayTitle) }),
            "avatars": .list(participants.prefix(3).enumerated().map { .string($0.offset == 0 ? LoomPeerAvatars.name($0.element.id) : LoomPeerAvatars.stackName($0.element.id, cut: 15)) }),
        ]
    }

    static func images(context: any AccountContextProtocol, participants: [EnginePeer]) -> LoomImageSource {
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { size in .avatar(size.height / 3 + 3) })
        avatars.update(participants.prefix(3).map { $0._asPeer() })
        return avatars
    }

    static func buttonTheme() -> ModalViewController.Theme {
        .init(background: theme.colors.listBackground, listBackground: theme.colors.background)
    }
}
