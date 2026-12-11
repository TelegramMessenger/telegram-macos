import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import HiddenChatHooks
import PeerAvatarHooks
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram

enum BusinessChatbotLoomLibrary {
    static func make(context: any AccountContextProtocol) -> (libraries: LoomLibraries, images: any FeaturePeerAvatarSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.businessChatbot])
        let artwork = BusinessChatbotArtwork(account: context.account)
        let avatars = FeaturePeerAvatars.make(account: context.account, fallback: artwork)
        let contacts = context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false))
            |> take(1)
            |> deliverOnMainQueue
        let visibility = FeatureHiddenChatsHooks.context(for: context.account)
        let pickerLoad = BusinessChatbotPickerLoad()

        libraries.implementSource("businessChatbot.settings") { _, call, update in
            if case let .record(current) = call.current, current["ready"]?.isTruthy == true { return {} }
            let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessConnectedBot(id: context.peerId))
                |> take(1)
                |> mapToSignal { connected -> Signal<(TelegramAccountConnectedBot?, EnginePeer?), NoError> in
                    guard let connected else { return .single((nil, nil)) }
                    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: connected.id))
                        |> take(1)
                        |> map { (connected, $0) }
                }
                |> deliverOnMainQueue
            let disposable = signal.start(next: { connected, peer in
                if let peer { artwork.botAvatars.update([peer._asPeer()]) }
                update(settings(connected, peer, context))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("businessChatbot.findBots") { args, _, update in
            guard let query = args.first?.text, !query.isEmpty else {
                update(.null)
                return {}
            }
            update(searchResults(nil, context))
            let disposable = (context.engine.contacts.searchRemotePeers(query: query) |> deliverOnMainQueue).start(next: { result in
                var seen: Set<PeerId> = []
                let peers = (result.0 + result.1).prefix(5).map(\.peer).filter { $0._asPeer().isBot && seen.insert($0.id).inserted }
                artwork.botAvatars.update(peers.map { $0._asPeer() })
                update(searchResults(peers, context))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("businessChatbot.chats") { args, _, update in
            let ids = peerIds(args.first ?? .null)
            guard !ids.isEmpty else {
                update(chats([], contacts: []))
                return {}
            }
            let signal = combineLatest(contacts, visibility.visibility) |> deliverOnMainQueue
            let disposable = signal.start(next: { list, currentVisibility in
                let visible = ids.filter { isCategory($0) || currentVisibility.allowsActivity(from: $0) }
                let categories = visible.filter(isCategory).map(category)
                avatars.update(categories)
                update(chats(visible, contacts: Set(list.peers.map(\.id))))
            })
            return { disposable.dispose() }
        }
        libraries.implement("businessChatbot.configuration") { args in
            guard args.count == 5 else { return .null }
            return configuration(bot: args[0].text, access: args[1].text, include: peerIds(args[2]), exclude: peerIds(args[3]), rights: (args[4].asList ?? []).map(\.text))
        }
        libraries.implement("businessChatbot.permissionCounter") { args in
            guard args.count == 2 else { return .null }
            return artwork.counter(args[0].text, expanded: args[1].isTruthy)
        }
        libraries.implementAction("businessChatbot.pickChats") { args, call in
            guard args.count == 4 else { return }
            let event = args[0].text
            let include = args[1].text == "include"
            let categories: [BusinessChatCategory] = args[2].text == "all" || include
                ? [include ? .newChats : .existingChats, .contacts, .nonContacts]
                : []
            let ids = peerIds(args[3])
            let selected = Set(ids.filter { visibility.current.allowsActivity(from: $0) })
            pickerLoad.disposable.set(contacts.start(next: { list in
                AppActions.perform(.businessSelectChats, context, BusinessSelectChatsRequest(
                    categories: categories,
                    categoriesTopSeparator: L.business.messageSelectPeersChatTypes,
                    categoriesBottomSeparator: L.business.messageSelectPeersChats,
                    selected: selected,
                    contacts: Set(list.peers.map(\.id)),
                    limit: 100,
                    limitReachedText: L.business.selectPeersLimit,
                    excludePeerIds: [context.peerId],
                    callback: { picked in
                        let kept = ids.filter { !visibility.current.allowsActivity(from: $0) && !picked.contains($0) }
                        call.send(event, [.list((picked + kept).map { .string(string($0)) })])
                        return .complete()
                    }
                ))
            }))
        }
        libraries.implementAction("businessChatbot.save") { args, _ in
            guard let configuration = args.first else { return }
            let bot = connectedBot(configuration)
            guard bot != nil || configuration == .null else { return }
            _ = context.engine.accountData.setAccountConnectedBot(bot: bot).start()
        }
        return (libraries, avatars)
    }

    static func searchResults(_ peers: [EnginePeer]?, _ context: any AccountContextProtocol) -> Value {
        .record([
            "loading": .bool(peers == nil),
            "bots": .list((peers ?? []).map { bot($0, context) }),
        ])
    }

    private static func category(_ id: PeerId) -> TelegramFilterCategory {
        TelegramFilterCategory(category: ChatListFilterPeerCategories(rawValue: Int32(id.id._internalGetInt64Value())))
    }

    static func chats(_ ids: [PeerId], contacts: Set<PeerId>) -> Value {
        let categories = ids.filter(isCategory).map(category)
        let peers = ids.filter { !isCategory($0) }
        return .record([
            "categories": .list(categories.map {
                .record(["id": .string(string($0.id)), "title": .string($0.displayTitle ?? ""), "avatar": .string(FeaturePeerAvatars.name($0.id))])
            }),
            "peers": .list(peers.map { .string(string($0)) }),
            "contacts": .list(peers.filter { contacts.contains($0) }.map { .string(string($0)) }),
        ])
    }

    private static func string(_ id: PeerId) -> String {
        String(id.toInt64())
    }

    private static func peerIds(_ value: Value) -> [PeerId] {
        (value.asList ?? []).compactMap { Int64($0.text).map { PeerId($0) } }
    }

    private static func isCategory(_ id: PeerId) -> Bool {
        id.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace
    }

    private static func bot(_ peer: EnginePeer, _ context: any AccountContextProtocol) -> Value {
        let username = peer.addressName ?? ""
        var business = true
        if let user = peer._asPeer() as? TelegramUser, let info = user.botInfo {
            business = info.flags.contains(.isBusiness)
        }
        return .record([
            "id": .string(string(peer.id)),
            "title": .string(peer._asPeer().displayTitle),
            "username": .string(username),
            "link": .string(String(decoding: (context.meUrlPrefix + username).utf16.prefix(16_384), as: UTF16.self)),
            "avatar": .string(BusinessChatbotArtwork.botPrefix + FeaturePeerAvatars.name(peer.id)),
            "business": .bool(business),
        ])
    }

    private static let rightKeys: [(String, TelegramBusinessBotRights)] = [
        ("reply", .reply), ("mark", .readMessages), ("deleteSent", .deleteSentMessages), ("deleteReceived", .deleteReceivedMessages),
        ("name", .editName), ("bio", .editBio), ("avatar", .editProfilePhoto), ("username", .editUsername),
        ("view", .viewGifts), ("sell", .sellGifts), ("settings", .changeGiftSettings), ("transfer", .transferAndUpgradeGifts), ("transferStars", .transferStars),
        ("stories", .manageStories),
    ]

    private static let categoryKeys: [(String, ChatListFilterPeerCategories, TelegramBusinessRecipients.Categories)] = [
        ("existingChats", .existingChats, .existingChats), ("newChats", .newChats, .newChats), ("contacts", .contacts, .contacts), ("nonContacts", .nonContacts, .nonContacts),
    ]

    private static func categoryId(_ category: ChatListFilterPeerCategories) -> PeerId {
        TelegramFilterCategory(category: category).id
    }

    static func settings(_ connected: TelegramAccountConnectedBot?, _ peer: EnginePeer?, _ context: any AccountContextProtocol) -> Value {
        var access = "all"
        var include: [PeerId] = []
        var exclude: [PeerId] = []
        var rights = ["reply", "mark", "deleteSent", "deleteReceived"]
        if let connected = connected {
            let recipients = connected.recipients
            let categories = categoryKeys.filter { recipients.categories.contains($0.2) }.map { categoryId($0.1) }
            if recipients.exclude {
                exclude = categories + recipients.additionalPeers.sorted()
            } else {
                access = "selected"
                include = categories + recipients.additionalPeers.sorted()
                exclude = recipients.excludePeers.sorted()
            }
            rights = rightKeys.filter { connected.rights.contains($0.1) }.map { $0.0 }
        }
        let botId = connected.map { string($0.id) } ?? ""
        return .record([
            "ready": .bool(true),
            "bot": peer.map { bot($0, context) } ?? .null,
            "access": .string(access),
            "include": .list(include.map { .string(string($0)) }),
            "exclude": .list(exclude.map { .string(string($0)) }),
            "rights": .list(rights.map { .string($0) }),
            "saved": configuration(bot: botId, access: access, include: include, exclude: exclude, rights: rights),
        ])
    }

    private static func configuration(bot: String, access: String, include: [PeerId], exclude: [PeerId], rights: [String]) -> Value {
        guard !bot.isEmpty, Int64(bot) != nil else { return .null }
        let all = access != "selected"
        let source = all ? exclude : include
        let categories = categoryKeys.filter { key in source.contains(categoryId(key.1)) }.map { Value.string($0.0) }
        var raw: TelegramBusinessBotRights = [.readMessages]
        for (key, right) in rightKeys where rights.contains(key) {
            raw.insert(right)
        }
        return .record([
            "bot": .string(bot),
            "exclude": .bool(all),
            "categories": .list(categories),
            "peers": .list(Set(source.filter { !isCategory($0) }).sorted().map { .string(string($0)) }),
            "excluded": .list(Set(exclude.filter { !isCategory($0) }).sorted().map { .string(string($0)) }),
            "rights": .int(Int(raw.rawValue)),
        ])
    }

    private static func connectedBot(_ value: Value) -> TelegramAccountConnectedBot? {
        guard case let .record(fields) = value, let id = Int64(fields["bot"]?.text ?? "") else { return nil }
        let names = Set((fields["categories"]?.asList ?? []).map { $0.text })
        var categories: TelegramBusinessRecipients.Categories = []
        for (name, _, category) in categoryKeys where names.contains(name) {
            categories.insert(category)
        }
        let peers = Set(peerIds(fields["peers"] ?? .null))
        let excluded = Set(peerIds(fields["excluded"] ?? .null))
        let rights = TelegramBusinessBotRights(rawValue: Int32(fields["rights"]?.asInt ?? 0))
        return TelegramAccountConnectedBot(id: PeerId(id), recipients: TelegramBusinessRecipients(categories: categories, additionalPeers: peers, excludePeers: excluded, exclude: fields["exclude"]?.isTruthy ?? true), rights: rights)
    }
}

private final class BusinessChatbotPickerLoad {
    let disposable = MetaDisposable()

    deinit {
        disposable.dispose()
    }
}

final class BusinessChatbotArtwork: LoomImageSource {
    static let botPrefix = "businessChatbotBot:"
    private static let counterPrefix = "businessChatbotCounter:"
    let botAvatars: any FeaturePeerAvatarSource
    private var counters: [String: (image: CGImage, size: CGSize)] = [:]
    private var counterColor: NSColor?

    init(account: Account) {
        botAvatars = FeaturePeerAvatars.make(account: account, fallback: nil, placeholderFont: { _ in .avatar(10) })
    }

    func counter(_ count: String, expanded: Bool) -> Value {
        let color = theme.colors.text
        if counterColor != color {
            counterColor = color
            counters.removeAll()
        }
        let name = Self.counterPrefix + count + (expanded ? ":up" : ":down")
        if counters[name] == nil {
            let image = generateAfterMedia(count, revealed: expanded)
            let size = image.systemSize
            let upright = NSImage(cgImage: image, size: size).precomposed(flipVertical: true)
            counters[name] = (upright, size)
        }
        guard let size = counters[name]?.size else { return .null }
        return .record(["name": .string(name), "width": .double(Double(size.width)), "height": .double(Double(size.height))])
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.botPrefix) || name.hasPrefix(Self.counterPrefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.botPrefix) {
            return botAvatars.loadImage(String(name.dropFirst(Self.botPrefix.count)), size: size, scale: scale, update: update)
        }
        update(counters[name]?.image, false)
        return nil
    }
}
