import AppAnalytics
import Cocoa
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum InviteJoinLoomLibrary {
    private final class Preview {
        let hash: String
        let interaction: (Peer) -> Void
        let action = InviteJoinAction()
        var destination: JoinLinkResult?

        init(hash: String, interaction: @escaping (Peer) -> Void) {
            self.hash = hash
            self.interaction = interaction
        }
    }

    static func make(context: any AccountContextProtocol, hash: String, interaction: @escaping (Peer) -> Void) -> LoomLibraries {
        let preview = Preview(hash: hash, interaction: interaction)
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAction("inviteJoin.request") { args, call in
            guard let event = args.first?.asString, let (screen, origin) = input(call),
                  let attempt = preview.action.begin(), let takeResult = preview.action.detach(attempt) else { return }
            _ = requestInviteJoin(context: context, hash: preview.hash, window: context.window, origin: origin, takeResult: takeResult) { result, status in
                preview.destination = result
                withExtendedLifetime(context) {
                    screen.handle(event, [.string(status)])
                }
                preview.destination = nil
            }
        }
        libraries.implementAction("inviteJoin.openDestination") { _, call in
            guard let (_, origin) = input(call), let destination = preview.destination else { return }
            preview.destination = nil
            openInviteJoinDestination(destination, context: context, origin: origin, interaction: preview.interaction)
        }
        libraries.implementAction("inviteJoin.openChannelLimit") { _, call in
            guard let (_, origin) = input(call) else { return }
            FeatureNavigationAppActions.showInactiveChannelsObserved(context, .join, analyticsContext: origin)
        }
        return libraries
    }

    static func withPresentation<T>(_ context: any AccountContextProtocol, inherited: AnalyticsContext?, _ build: (AnalyticsContext) throws -> T) rethrows -> T {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        return try build(origin)
    }

    static func state(_ invite: ExternalJoiningChatState.Invite) -> [String: Value] {
        [
            "name": .string(invite.title),
            "about": invite.about.map(Value.string) ?? .null,
            "participants": .int(Int(invite.participantsCount)),
            "channel": .bool(invite.flags.isChannel),
            "broadcast": .bool(invite.flags.isBroadcast),
            "scam": .bool(invite.flags.isScam),
            "fake": .bool(invite.flags.isFake),
            "verified": .bool(invite.flags.isVerified),
        ]
    }

    static func makeModal(_ screen: LoomScreenController, interactions: ModalInteractions?, size: NSSize, context: any AccountContextProtocol, invite: ExternalJoiningChatState.Invite, origin: AnalyticsContext) -> LoomModalController {
        screen.analyticsContext = origin
        screen.images = avatar(context: context, title: invite.title, photo: invite.photoRepresentation)
        let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
        modal.analyticsContext = origin
        return modal
    }

    public static func avatar(context: any AccountContextProtocol, title: String, photo: TelegramMediaImageRepresentation?) -> LoomImageSource {
        let peer = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(0)), title: title, photo: [photo].compactMap { $0 }, participantCount: 0, role: .member, membership: .Left, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        return InviteJoinAvatar(account: context.account, peer: peer)
    }

    private static func input(_ call: LoomCall) -> (LoomScreenController, AnalyticsContext)? {
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view),
              let origin = screen.analyticsContext else { return nil }
        return (screen, origin)
    }
}

private final class InviteJoinAvatar: LoomImageSource {
    let account: Account
    let peer: TelegramGroup

    init(account: Account, peer: TelegramGroup) {
        self.account = account
        self.peer = peer
    }

    func handles(_ name: String) -> Bool {
        name == "inviteJoin:avatar"
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard handles(name) else { return nil }
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
        let signal = peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(30), synchronousLoad: false, disableForum: true)
        let disposable = (signal |> deliverOnImageDisplayQueue).start(next: { image, animated in
            update(image, animated)
        })
        return LoomImageRequest { disposable.dispose() }
    }
}

func requestInviteJoin(context: any AccountContextProtocol, hash: String, window: Window, origin: AnalyticsContext, takeResult: @escaping (Bool) -> Bool, deliver: @escaping (JoinLinkResult?, String) -> Void) -> Disposable {
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let signal = context.engine.peers.joinChatInteractively(with: hash) |> take(1) |> deliverOnMainQueue
    return origin.preservingPresentation(showModalProgress(signal: signal, for: window)).start(next: { result in
        if takeResult(true) {
            deliver(result, "joined")
        }
    }, error: { error in
        guard takeResult(false) else { return }
        let status: String
        switch error {
        case .requestSent: status = "requestSent"
        case .tooMuchJoined: status = "tooMuchJoined"
        case .tooMuchUsers: status = "tooMuchUsers"
        case .flood: status = "flood"
        case .generic: status = "generic"
        }
        deliver(nil, status)
    }, completed: {
        if takeResult(false) {
            deliver(nil, "empty")
        }
    })
}

func openInviteJoinDestination(_ result: JoinLinkResult, context: any AccountContextProtocol, origin: AnalyticsContext, interaction: (Peer) -> Void) {
    switch result {
    case let .joined(peer):
        guard let peer else { return }
        let presentation = origin.restricting(peerId: peer.id).beginPresentation()
        defer { presentation.end() }
        interaction(peer._asPeer())
    case let .webView(webView):
        FeatureNavigationAppActions.openJoinChatBotWebViewObserved(context, webView.botPeer.id, webView.url, webView.queryId, webView.peerId, analyticsContext: origin)
    }
}
