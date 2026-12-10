import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import FoundationUtils
import Localization
import InAppSettings
import Strings
import ShortPeerRow
import HiddenChatHooks
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram

enum QuickSwitcherLoomLibrary {
    struct Entry {
        enum Kind {
            case header(String)
            case peer(account: Account, peer: Peer, target: PeerId, secret: Bool, separator: Bool, saved: Bool)
            case addAccount
            case empty
        }
        let kind: Kind
    }

    struct Topic {
        let threadId: Int64
        let title: String
        let iconFileId: Int64?
        let letterIcon: TelegramMediaFile?
        let peer: Peer?
    }

    static func make(context: any AccountContextProtocol, source: QuickSwitcherSource) -> (libraries: LoomLibraries, images: QuickSwitcherImages) {
        let peers: (String) -> Signal<[Entry], NoError>
        switch source {
        case .quick:
            let recentlyUsed = Array((AppActions.perform(.quickSwitcherRecentlyPeerUsed, context) ?? []).prefix(3))
            peers = { quickEntries(context: context, recentlyUsed: recentlyUsed, query: $0) }
        case .accounts:
            peers = { accountEntries(context: context, query: $0) }
        }
        let topics: (PeerId) -> Signal<[Topic], NoError> = { peerId in
            forumTopics(context: context, peerId: peerId)
        }
        return make(context: context, peers: peers, topics: topics)
    }

    static func make(context: any AccountContextProtocol, peers: @escaping (String) -> Signal<[Entry], NoError>, topics: @escaping (PeerId) -> Signal<[Topic], NoError>) -> (libraries: LoomLibraries, images: QuickSwitcherImages) {
        let libraries = LoomLibraries([LoomTelegramLibraries.quickSwitcher])
        let images = QuickSwitcherImages(fallback: (context as? LoomUIContextProviding)?.loomImages)

        libraries.implementSource("quickSwitcher.peers") { args, _, update in
            let disposable = (peers(args.first?.text ?? "") |> deliverOnMainQueue).start(next: { entries in
                update(record(entries, images: images))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("quickSwitcher.topics") { args, call, update in
            let value: String
            let generation: Int
            if case let .record(request) = args.first {
                value = request["peer"]?.text ?? ""
                generation = request["generation"]?.asInt ?? 0
            } else {
                value = args.first?.text ?? ""
                generation = 0
            }
            guard let raw = Int64(value) else {
                update(.record(["peer": "", "generation": .int(generation), "ready": .bool(false), "items": .list([])]))
                return {}
            }
            let account = context.account
            let disposable = (showModalProgress(signal: topics(PeerId(raw)), for: context.window) |> deliverOnMainQueue).start(next: { [weak origin = call.origin as? NSView] topics in
                let stickers = origin.flatMap { LoomStickerFiles.owner(of: $0) }
                update(.record(["peer": .string(value), "generation": .int(generation), "ready": .bool(true), "items": .list(topics.map { topicRecord($0, account: account, images: images, stickers: stickers) })]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("quickSwitcher.openChat") { args, _ in
            guard args.count == 2, let raw = Int64(args[0].text) else { return }
            let peerId = PeerId(raw)
            var messageId: MessageId?
            if case let .followResolvedName(_, _, postId, _, _, _, _) = AppActions.perform(.quickSwitcherInAppLink, context, (args[1].text as NSString, peerId)) ?? .other, let postId {
                messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: postId)
            }
            AppActions.perform(.quickSwitcherNavigateToChatWithFocus, context, (context.bindings.rootNavigation(), .peer(peerId), messageId))
        }
        libraries.implementAction("quickSwitcher.openTopic") { args, _ in
            guard args.count == 2, let peer = Int64(args[0].text), let thread = Int64(args[1].text) else { return }
            _ = AppActions.perform(.quickSwitcherOpenForumTopic, context, (thread, PeerId(peer), true))
        }
        libraries.implementAction("quickSwitcher.switchAccount") { args, _ in
            guard let raw = args.first.flatMap({ Int64($0.text) }) else { return }
            context.sharedContext.switchToAccount(id: AccountRecordId(rawValue: raw), action: nil)
        }
        libraries.implementAction("quickSwitcher.addAccount") { _, _ in
            context.sharedContext.beginNewAuth(testingEnvironment: false)
        }
        libraries.implementAction("quickSwitcher.accountsLimit") { args, _ in
            AppActions.perform(.quickSwitcherShowAccountsLimit, context, args.first?.asInt ?? normalAccountsLimit)
        }
        return (libraries, images)
    }

    static func record(_ entries: [Entry], images: QuickSwitcherImages) -> Value {
        .record([
            "ready": .bool(true),
            "accountsLimit": .int(normalAccountsLimit),
            "items": .list(entries.map { entry in
                switch entry.kind {
                case let .header(id):
                    return .record(["kind": "header", "id": .string(id)])
                case .addAccount:
                    return .record(["kind": "addAccount", "id": "addAccount"])
                case .empty:
                    return .record(["kind": "empty", "id": "empty"])
                case let .peer(account, peer, target, secret, separator, saved):
                    images.avatars(for: account).update([peer])
                    let id = String(peer.id.toInt64())
                    let lookSaved = saved && peer.id == account.peerId
                    let markWidth = lookSaved ? nil : peerStatusControlSize(peer, left: false)?.width
                    let leftMark = !lookSaved && hasPeerStatusControl(peer, left: true)
                    return .record([
                        "kind": "peer",
                        "id": .string(String(target.toInt64())),
                        "title": .string(peer.displayTitle),
                        "saved": .bool(lookSaved),
                        "avatar": .string(QuickSwitcherImages.name(account: account, lookSaved ? LoomPeerAvatars.savedLookName(peer.id, accountPeerId: account.peerId) : LoomPeerAvatars.name(peer.id))),
                        "secret": .bool(secret),
                        "forum": .bool(TelegramUtilsHooks.shared.peerIsForum(peer)),
                        "separator": .bool(separator),
                        "mark": .string(markWidth == nil ? "" : "peerStatus:\(id)"),
                        "markWidth": .int(Int(markWidth ?? 16)),
                        "leftMark": .string(leftMark ? "peerStatus:\(id):left" : ""),
                        "account": .string(String(account.id.int64)),
                        "premium": .bool(peer.isPremium),
                    ])
                }
            }),
        ])
    }

    private static func hasPeerStatusControl(_ peer: Peer, left: Bool) -> Bool {
        (peer.isVerified || peer.isScam || peer.isFake || peer.isPremium || peer.emojiStatus != nil) && !left || (left && peer.verificationIconFileId != nil)
    }

    private static func peerStatusControlSize(_ peer: Peer, left: Bool) -> NSSize? {
        guard hasPeerStatusControl(peer, left: left) else { return nil }
        var addition: NSSize = .zero
        if peer.isScam || peer.isFake {
            addition.width += 20
        }
        if peer.isVerified && peer.emojiStatus != nil, !left {
            addition.width += 18
        }
        return NSMakeSize(16 + addition.width, 16 + addition.height)
    }

    private static func topicRecord(_ topic: Topic, account: Account, images: QuickSwitcherImages, stickers: LoomStickerFiles?) -> Value {
        var icon = ""
        var avatar = ""
        if let fileId = topic.iconFileId {
            icon = "emoji:\(fileId)"
        } else if let file = topic.letterIcon, let stickers {
            icon = stickers.register(file) + ":inline"
        } else if let peer = topic.peer {
            images.avatars(for: account).update([peer])
            avatar = QuickSwitcherImages.name(account: account, LoomPeerAvatars.name(peer.id))
        }
        return .record(["id": .string(String(topic.threadId)), "title": .string(topic.title), "icon": .string(icon), "avatar": .string(avatar)])
    }

    static func entries(_ peers: [AccountWithInfo], recentlyUsed: [(AccountWithInfo, PeerId?)], displayAsSaved: Bool, canAddAccount: Bool = false) -> [Entry] {
        var entries: [Entry] = []
        if !recentlyUsed.isEmpty {
            entries.append(.init(kind: .header("recently")))
        }
        var listed: Set<PeerId> = []
        for (info, secret) in recentlyUsed where !listed.contains(info.peer.id) {
            entries.append(.init(kind: .peer(account: info.account, peer: info.peer, target: secret ?? info.peer.id, secret: secret != nil, separator: info.peer.id != recentlyUsed.last?.0.peer.id, saved: displayAsSaved)))
            listed.insert(info.peer.id)
        }
        if !recentlyUsed.isEmpty {
            entries.append(.init(kind: .header("popular")))
        }
        for info in peers where !listed.contains(info.peer.id) {
            entries.append(.init(kind: .peer(account: info.account, peer: info.peer, target: info.peer.id, secret: false, separator: true, saved: displayAsSaved)))
            listed.insert(info.peer.id)
        }
        if entries.isEmpty {
            entries.append(.init(kind: .empty))
        } else if canAddAccount {
            entries.append(.init(kind: .addAccount))
        }
        return entries
    }

    private static func quickEntries(context: any AccountContextProtocol, recentlyUsed: [PeerId], query: String) -> Signal<[Entry], NoError> {
        let account = context.account
        return FeatureHiddenChatsHooks.context(for: account).visibility |> mapToSignal { hiddenChats -> Signal<[Entry], NoError> in
            if query.isEmpty {
                return combineLatest(context.engine.peers.recentPeers() |> take(1), account.postbox.multiplePeersView(recentlyUsed) |> take(1))
                    |> deliverOn(prepareQueue)
                    |> mapToSignal { recentPeers, view -> Signal<[Entry], NoError> in
                        var peers: [Peer] = []
                        if case let .peers(list) = recentPeers {
                            peers = list.filter { hiddenChats.allowsActivity(from: $0.id) }
                        }
                        let popular = peers.map { AccountWithInfo(account: account, peer: $0) }
                        let recentlyUsed = recentlyUsed.filter { hiddenChats.allowsActivity(from: $0) }
                        let secretPartners = recentlyUsed.compactMap { (view.peers[$0] as? TelegramSecretChat)?.associatedPeerId }
                        let partners: Signal<[PeerId: Peer], NoError> = secretPartners.isEmpty ? .single([:]) : account.postbox.multiplePeersView(secretPartners) |> take(1) |> map { $0.peers }
                        return partners |> map { partners in
                            var recent: [(AccountWithInfo, PeerId?)] = []
                            for peerId in recentlyUsed {
                                guard let peer = view.peers[peerId] else { continue }
                                if let secret = peer as? TelegramSecretChat {
                                    if let partnerId = secret.associatedPeerId, let partner = partners[partnerId] {
                                        recent.append((AccountWithInfo(account: account, peer: partner), secret.id))
                                    } else if secretPartners.isEmpty {
                                        recent.append((AccountWithInfo(account: account, peer: peer), nil))
                                    }
                                } else {
                                    recent.append((AccountWithInfo(account: account, peer: peer), nil))
                                }
                            }
                            return entries(popular, recentlyUsed: recent, displayAsSaved: true)
                        }
                    }
            }
            var all = query.transformKeyboard
            all.insert(query.lowercased(), at: 0)
            all = all.uniqueElements
            let localPeers = combineLatest(all.map { account.postbox.searchPeers(query: $0) }) |> map { result in
                result.reduce([], { $0 + $1 }).compactMap { $0.chatMainPeer }.filter { !($0 is TelegramSecretChat) }
            }
            let remotePeers = Signal<[Peer], NoError>.single([]) |> then(context.engine.contacts.searchRemotePeers(query: query.lowercased()) |> map { $0.0.map { $0.peer._asPeer() } + $0.1.map { $0.peer._asPeer() } })
            return combineLatest(combineLatest(localPeers, remotePeers), account.postbox.loadedPeerWithId(context.peerId))
                |> map { values, me -> [Entry] in
                    let (local, remote) = values
                    var peers = (local + remote).filter { hiddenChats.allowsActivity(from: $0.id) } + remote.filter { hiddenChats.showsAsStranger($0, query: query) }
                    let lowered = query.lowercased()
                    if L.peer.savedMessages.lowercased().hasPrefix(lowered) || NSLocalizedString("Peer.SavedMessages", comment: "nil").lowercased().hasPrefix(lowered) {
                        peers.insert(me, at: 0)
                    }
                    return entries(uniquePeers(from: peers).map { AccountWithInfo(account: account, peer: $0) }, recentlyUsed: [], displayAsSaved: true)
                }
                |> runOn(prepareQueue)
        }
    }

    private static func accountEntries(context: any AccountContextProtocol, query: String) -> Signal<[Entry], NoError> {
        let premiumIsBlocked = context.premiumIsBlocked
        return context.sharedContext.activeAccountsWithInfo |> take(1) |> deliverOn(prepareQueue) |> map { primary, accounts in
            let lowered = query.lowercased()
            let peers = accounts.sorted(by: { lhs, _ in lhs.account.id == primary }).filter {
                query.isEmpty || $0.peer.displayTitle.lowercased().contains(lowered)
            }
            let limit = premiumIsBlocked ? normalAccountsLimit : normalAccountsLimit + 1
            return entries(peers, recentlyUsed: [], displayAsSaved: false, canAddAccount: limit > peers.count)
        }
    }

    private static func forumTopics(context: any AccountContextProtocol, peerId: PeerId) -> Signal<[Topic], NoError> {
        return (AppActions.perform(.quickSwitcherForumChatListView, context, peerId) ?? .never()) |> filter { !$0.list.isLoading } |> take(1) |> map { update in
            update.list.items.reversed().map { item in
                let threadId: Int64
                switch item.id {
                case let .forum(id): threadId = id
                case let .chatList(id): threadId = id.toInt64()
                }
                let info = item.threadData?.info
                let peer = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer()
                return Topic(
                    threadId: threadId,
                    title: info?.title ?? peer?.displayTitle ?? "",
                    iconFileId: info?.icon,
                    letterIcon: info.flatMap { $0.icon == nil ? AppActions.perform(.quickSwitcherMakeTopicIconFile, context, ($0.title, $0.iconColor, threadId == 1)) : nil },
                    peer: info == nil ? peer : nil
                )
            }
        }
    }
}

final class QuickSwitcherImages: LoomImageSource {
    private static let prefix = "quickSwitcher:"
    private let fallback: LoomImageSource?
    private var avatars: [Int64: LoomPeerAvatars] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    static func name(account: Account, _ image: String) -> String {
        prefix + "\(account.id.int64):" + image
    }

    func avatars(for account: Account) -> LoomPeerAvatars {
        let id = account.id.int64
        if let current = avatars[id] { return current }
        let created = LoomPeerAvatars(account: account, fallback: nil)
        avatars[id] = created
        return created
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(QuickSwitcherImages.prefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(QuickSwitcherImages.prefix) && fallback?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !name.hasPrefix(QuickSwitcherImages.prefix), let fallback else { return loadImage(name, size: size, scale: scale, update: update) }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(QuickSwitcherImages.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        let rest = name.dropFirst(QuickSwitcherImages.prefix.count)
        guard let colon = rest.firstIndex(of: ":"), let account = Int64(rest[rest.startIndex..<colon]), let avatars = avatars[account] else {
            update(nil, false)
            return nil
        }
        return avatars.loadImage(String(rest[rest.index(after: colon)...]), size: size, scale: scale, update: update)
    }
}
