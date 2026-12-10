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
        let peerKind: Value
        switch (peerViewMainPeer(view) as? TelegramChannel)?.info {
        case .broadcast?: peerKind = .string("broadcast")
        case .group?: peerKind = .string("group")
        case nil: peerKind = .null
        }
        return .record(["link": link.map(Value.string) ?? .null, "peerKind": peerKind])
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let revoke = MetaDisposable()
        var link: String?
        libraries.implementSource("invitePermanent.state") { _, _, update in
            let disposable = (context.account.viewTracker.peerView(peerId) |> map(value) |> distinctUntilChanged |> deliverOnMainQueue).start(next: { value in
                if case let .record(record) = value {
                    link = record["link"]?.asString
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
