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

public enum JoinLinkPreviewLoomLibrary {
    static func make(context: any AccountContextProtocol, hash: String, join: ExternalJoiningChatState, origin: AnalyticsContext, interaction: @escaping (Peer) -> Void) -> (libraries: LoomLibraries, onResult: (Value) -> Void) {
        let invite: ExternalJoiningChatState.Invite?
        if case let .invite(value) = join {
            invite = value
        } else {
            invite = nil
        }
        let submission = JoinLinkPreviewSubmission(context: context, hash: hash, interaction: interaction)
        let libraries = preview(account: context.account, title: invite?.title, photo: invite?.photoRepresentation,
                                participants: invite?.participants?.map { $0._asPeer() }, count: invite?.participantsCount,
                                onDispose: submission.cancel)
        libraries.implementAction("inviteJoin.join") { args, call in
            guard let event = args.first?.asString, let screen = screen(call), let window = screen.window else { return }
            submission.join(window: window, origin: origin) { [weak screen] status, peer in
                _ = screen?.handle(event, [.string(status), peer])
            }
        }
        libraries.implementAction("inviteJoin.cancelJoin") { _, _ in submission.cancel() }
        libraries.implementAction("inviteJoin.openDestination") { _, _ in submission.openWebView() }
        libraries.implementAction("inviteJoin.openChannelLimit") { _, _ in
            FeatureNavigationAppActions.showInactiveChannelsObserved(context, .join, analyticsContext: origin)
        }
        return (libraries, submission.finish)
    }

    #if DEBUG
    public static func preview(context: (any AccountContextProtocol)?, title: String, photo: TelegramMediaImageRepresentation?, participants: [Peer], count: Int32) -> LoomLibraries {
        preview(account: context?.account, title: title, photo: photo, participants: participants, count: count, onDispose: {})
    }
    #endif

    private static func preview(account: Account?, title: String?, photo: TelegramMediaImageRepresentation?, participants: [Peer]?, count: Int32?, onDispose: @escaping () -> Void) -> LoomLibraries {
        let group = group(title: title ?? "", photo: photo, count: count ?? 0)
        var peers: [String: Peer] = ["joinLinkPreview:group": group]
        for (index, peer) in (participants ?? []).enumerated() {
            peers["joinLinkPreview:member:\(index)"] = peer
        }
        let data: Value = .record([
            "title": title.map(Value.string) ?? .null,
            "count": count.map { .int(Int($0)) } ?? .null,
            "participants": participants.map { .list($0.map(participant)) } ?? .null,
        ])
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("inviteJoin.preview") { _, call, update in
            if let screen = screen(call) {
                screen.images = JoinLinkPreviewImages(account: account, peers: peers, fallback: screen.images)
            }
            update(data)
            return onDispose
        }
        return libraries
    }

    private static func participant(_ peer: Peer) -> Value {
        switch peer {
        case let user as TelegramUser:
            return .record([
                "kind": .string("user"),
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
                "firstName": user.firstName.map(Value.string) ?? .null,
                "lastName": user.lastName.map(Value.string) ?? .null,
                "phone": user.phone.map(Value.string) ?? .null,
            ])
        case let filter as TelegramFilterCategory:
            return .record(["kind": .string("filter"), "category": .int(Int(filter.category.rawValue))])
        case is TelegramStoryRepostPeerObject:
            return .record(["kind": .string("repost")])
        default:
            return .record(["title": .string(peer.rawDisplayTitle)])
        }
    }

    static func group(title: String, photo: TelegramMediaImageRepresentation?, count: Int32) -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(0)), title: title, photo: [photo].compactMap { $0 }, participantCount: Int(count), role: .member, membership: .Left, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    static func modal(_ screen: LoomScreenController, interactions: ModalInteractions?, size: NSSize, origin: AnalyticsContext) -> LoomModalController {
        screen.analyticsContext = origin
        let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
        modal.analyticsContext = origin
        return modal
    }

    private static func screen(_ call: LoomCall) -> LoomScreenController? {
        (call.origin as? NSView).flatMap(LoomScreenController.owner(of:))
    }
}

private final class JoinLinkPreviewImages: LoomImageSource {
    private let account: Account?
    private let peers: [String: Peer]
    private let fallback: LoomImageSource?
    private let remainingPrefix = "joinLinkPreview:remaining:"

    init(account: Account?, peers: [String: Peer], fallback: LoomImageSource?) {
        self.account = account
        self.peers = peers
        self.fallback = (fallback as? JoinLinkPreviewImages)?.fallback ?? fallback
    }

    func handles(_ name: String) -> Bool {
        peers[name] != nil || name.hasPrefix(remainingPrefix) || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let signal: Signal<(CGImage?, Bool), NoError>
        if let peer = peers[name] {
            guard let account else { return nil }
            if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
                let icon = theme.icons.deletedAccount
                let colors = theme.colors.peerColors(Int(user.id.id._internalGetInt64Value() % 7))
                let iconSize = icon.backingSize.aspectFitted(NSMakeSize(min(50, size.width - 20), min(50, size.height - 20)))
                signal = generateEmptyPhoto(size, type: .icon(colors: colors, icon: icon, iconSize: iconSize, cornerRadius: nil), bubble: peer.isMonoForum)
                    |> map { ($0, false) }
            } else {
                let font = NSFont.avatar(name == "joinLinkPreview:group" ? 30 : 20)
                let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
                signal = peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: font, disableForum: true)
            }
        } else if name.hasPrefix(remainingPrefix), let count = Int(name.dropFirst(remainingPrefix.count)), count > 0,
                  let icon = remainingIcon(count) {
            signal = generateEmptyPhoto(size, type: .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize, cornerRadius: nil), bubble: false)
                |> map { ($0, false) }
        } else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        let disposable = (signal |> deliverOnImageDisplayQueue).start(next: { image, animated in
            update(image, animated)
        })
        return LoomImageRequest { disposable.dispose() }
    }

    private func remainingIcon(_ count: Int) -> CGImage? {
        let text = count.prettyNumber
        let fontSize: CGFloat = text.count == 1 ? 18 : text.count == 2 ? 15 : 13
        return generateImage(NSMakeSize(46, 46), contextGenerator: { size, context in
            context.clear(NSMakeRect(0, 0, size.width, size.height))
            let attributed = NSAttributedString.initialize(string: "+\(text)", color: .white, font: .medium(fontSize))
            guard let layout = TextSystem.shapeAttributedText(attributed, maxWidth: size.width - 4, alignment: .leading, lineLimit: 1, truncation: .middle),
                  let line = layout.lines.first else { return }
            context.textPosition = NSMakePoint(floorToScreenPixels(System.backingScale, (size.width - layout.size.width) / 2) - 1,
                                               floorToScreenPixels(System.backingScale, (size.height - layout.lineHeight) / 2) + 4)
            CTLineDraw(line, context)
        })
    }
}

private final class JoinLinkPreviewSubmission {
    private let context: any AccountContextProtocol
    private let hash: String
    private let interaction: (Peer) -> Void
    private let action = InviteJoinAction()
    private let request = MetaDisposable()
    private var destination: (result: JoinLinkResult, origin: AnalyticsContext)?

    init(context: any AccountContextProtocol, hash: String, interaction: @escaping (Peer) -> Void) {
        self.context = context
        self.hash = hash
        self.interaction = interaction
    }

    deinit {
        request.dispose()
    }

    func join(window: Window, origin inherited: AnalyticsContext, deliver: @escaping (String, Value) -> Void) {
        guard let attempt = action.begin() else { return }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited)
        let subscription = MetaDisposable()
        request.set(subscription)
        subscription.set(requestInviteJoin(context: context, hash: hash, window: window, origin: origin, takeResult: { [weak self] terminal in
            self?.action.take(attempt, terminal: terminal) == true
        }, deliver: { [weak self] result, status in
            guard let self else { return }
            guard let result else {
                deliver(status, .null)
                return
            }
            self.destination = (result, origin)
            defer { self.destination = nil }
            switch result {
            case let .joined(peer):
                deliver(status, peer.map { .int(Int($0.id.toInt64())) } ?? .null)
            case .webView:
                deliver("webView", .null)
            }
        }))
    }

    func finish(_ value: Value) {
        guard let destination else { return }
        defer { request.dispose() }
        guard case let .joined(peer?) = destination.result, value.asInt == Int(peer.id.toInt64()) else { return }
        self.destination = nil
        openInviteJoinDestination(destination.result, context: context, origin: destination.origin, interaction: interaction)
    }

    func openWebView() {
        guard let destination, case .webView = destination.result else { return }
        self.destination = nil
        openInviteJoinDestination(destination.result, context: context, origin: destination.origin, interaction: interaction)
    }

    func cancel() {
        action.close()
        request.dispose()
    }
}
