import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import LoomCore
import LoomTelegram

enum InvitePermanentLoomLibrary {
    static func value(_ view: PeerView) -> Value {
        let link: String?
        if let cachedData = view.cachedData as? CachedChannelData {
            link = cachedData.exportedInvitation?.link
        } else if let cachedData = view.cachedData as? CachedGroupData {
            link = cachedData.exportedInvitation?.link
        } else {
            link = nil
        }
        let channel = peerViewMainPeer(view)?.isChannel ?? false
        return .record(["ready": .bool(link != nil), "link": .string(link ?? ""), "channel": .bool(channel)])
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let revoke = MetaDisposable()
        var link: String?
        libraries.implementSource("invitePermanent.state") { _, _, update in
            let disposable = (context.account.viewTracker.peerView(peerId) |> map(value) |> distinctUntilChanged |> deliverOnMainQueue).start(next: { value in
                if case let .record(record) = value, record["ready"]?.isTruthy == true {
                    link = record["link"]?.text
                } else {
                    link = nil
                }
                update(value)
            })
            return {
                disposable.dispose()
                revoke.dispose()
            }
        }
        libraries.implementAction("invitePermanent.copy") { _, _ in
            if let link { copyToClipboard(link) }
        }
        libraries.implementAction("invitePermanent.share") { _, _ in
            if let link { AppActions.perform(.inviteLinksShareLink, context, (link, context.window)) }
        }
        libraries.implementAction("invitePermanent.revoke") { _, _ in
            revoke.set(context.engine.peers.revokePersistentPeerExportedInvitation(peerId: peerId).start())
        }
        return libraries
    }
}
