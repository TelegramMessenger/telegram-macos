import AlbumGeometry
import ChatPollRules
import CLoomHost
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

struct ClientChatHeader {
    var title = ""
    var status = ""
    var typing = ""
    var connection = ""
    var writable = true
    var attachable = false
    var bannedAttachments = TelegramChatBannedRightsFlags()
    var isSlow = false
    var muted = false
    var isClosed = false
    var isBot = false
    var isEmpty = false
    var pinnable = false
    var isCallable = false
    var isScheduled = false
    var hasScheduled = false
    var isSeen = false
    var topics: ClientTopicView?

    func canAttach(offersStart: Bool) -> Bool { writable && attachable && !isClosed && !offersStart }
}

protocol ClientHistoryDelegate: AnyObject {
    func history(_ history: ClientHistory, header: ClientChatHeader)
    func history(_ history: ClientHistory, newest unread: Int?)
    func history(_ history: ClientHistory, open peerId: PeerId)
    func history(_ history: ClientHistory, show id: MessageId)
    func history(_ history: ClientHistory, enter topic: Int64)
    func history(_ history: ClientHistory, menu message: Message, asGroup: Bool)
    func history(_ history: ClientHistory, press file: ClientItem)
    func history(_ history: ClientHistory, toggle item: ClientTodo.Item, in id: MessageId)
    func history(_ history: ClientHistory, visit link: String)
    func history(_ history: ClientHistory, command text: String)
    func historyCalls(_ history: ClientHistory, _ message: Message?)
    func historyRemoved(_ history: ClientHistory)
    func history(_ history: ClientHistory, react reaction: MessageReaction.Reaction, to message: Message)
    func history(_ history: ClientHistory, vote answers: [Data], in message: Message, _ failed: @escaping () -> Void)
    func history(_ history: ClientHistory, voters id: MessageId)
    func history(_ history: ClientHistory, wait poll: TelegramMediaPoll)
    func history(_ history: ClientHistory, press button: ReplyMarkupButton, in message: Message)
    func history(_ history: ClientHistory, keyboard message: Message?)
}

final class ClientHistory {
    private enum Goal { case bottom, unread, message(MessageId) }

    private static let page = 60
    private static let nearEnd: CGFloat = 80

    let place: PeerAndThreadId
    let isScheduled: Bool
    let screen: Screen
    let labels: ClientLabels
    private let account: Account
    private let engine: TelegramEngine
    private let thread: ClientThread?
    private let cache = ClientRows()
    private let media: ClientMedia
    private let avatars: ClientAvatars
    private let appearance: ClientAppearance
    private var clock = ""
    private var rowAnimation = 0.0
    private var rings: [Double] = []
    private let view = MetaDisposable()
    private let disposables = DisposableSet()
    private weak var delegate: ClientHistoryDelegate?
    private(set) var entries: [MessageHistoryEntry] = []
    private(set) var rows: [ClientRow] = []
    private var messages: [Int: MessageId] = [:]
    private var header = ClientChatHeader()
    private var hidesIncomingLinks = true
    private var width: CGFloat = 0
    private var read: MessageIndex?
    private var unread: MessageIndex?
    private var opened = false
    private var hasTopic = false
    private var earlier: MessageIndex?
    private var later: MessageIndex?
    private var missesLater = false
    private var loading = true
    private let isQuiet: Bool
    private let presence: ClientPresence
    var isLoading: Bool { loading }
    var count: Int { rows.count }
    private var goal: Goal? = .unread
    private var isAway = false
    private var unreadCount = 0
    private var typing: ClientTimer?
    private var votes: [MessageId: ChatPollRules.Vote] = [:]
    private(set) var reactions: PeerReactionSettings?
    private var details: [String: Value] = [:]
    private var glow: (key: Int, step: Int, timer: ClientTimer)?
    private static let glowSteps = 25
    private var selected: Set<MessageId>?
    private var spacing: CGFloat = 0
    private var slide: ClientTimer?

    var peerId: PeerId { place.peerId }

    init(_ app: ClientApp, account: Account, place: PeerAndThreadId, isScheduled: Bool = false, media: ClientMedia, avatars: ClientAvatars, topics: ClientTopics, delegate: ClientHistoryDelegate) throws {
        self.isScheduled = isScheduled
        (self.media, self.avatars, appearance, isQuiet, presence) = (media, avatars, app.appearance, app.isWalking, app.presence)
        self.account = account
        self.place = place
        let peerId = place.peerId
        thread = place.threadId.map { ClientThread(account, peerId: peerId, id: $0) }
        self.delegate = delegate
        header.isScheduled = isScheduled
        engine = TelegramEngine(account: account)
        labels = ClientLabels(app.strings, events: app.events, account: account.peerId)
        let cache = cache
        screen = try app.screen("chat.history.list.drawn", libraries: { libraries in
            libraries.implement("app.rowData") { cache.value($0.first?.asInt ?? 0) }
        })
        (rowAnimation, screen.structuralAnimation) = (screen.structuralAnimation, 0)
        media.changed = { [weak self] in
            self?.layout()
            self?.advance()
        }
        media.advanced = { [weak self] in self?.advance() }
        screen.draw { [weak screen] name, canvas, rect in topics.draw(name, canvas, rect, on: screen) || media.draw(name, canvas, rect, on: screen, inlineInk: canvas.inlineInk) || avatars.draw(name, canvas, rect, on: screen) }
        screen.repainted = { [weak self] in self?.layout() }
        screen.backdrop = { ClientBackdrop.current.draw($0, $1) }
        screen.resized = { [weak self] size in
            guard let self, abs(size.width - self.width) > 0.5 else { return }
            self.width = size.width
            self.layout()
        }
        screen.settled = { [weak self] in self?.settle() ?? false }
        screen.tapped = { [weak self] in self?.tap($0) }
        screen.emitted = { [weak self] name, arguments in
            if name == "drawnTopic" {
                if let key = arguments.first?.asInt, let row = self?.rows.first(where: { $0.key == key }), let region = row.regions.first { self?.act(region.action, in: row) }
                return true
            }
            guard arguments.count > 1, let key = arguments[0].asInt ?? arguments[0].asString.flatMap({ Int($0) }) else { return false }
            if name.hasPrefix("chatAudio") {
                if let item = self?.message(key).flatMap(media.item) { self?.control(item, name == "chatAudio" ? nil : arguments) }
                return true
            }
            if name == "drawnReaction" {
                if let self, arguments.dropFirst(2).first?.asString != "hold", let message = self.message(key), let reaction = arguments[1].asString.flatMap(ReactionRules.reaction) { self.delegate?.history(self, react: reaction, to: message) }
                return true
            }
            guard name == "drawnRow", let self else { return false }
            let tile: MessageId?
            switch arguments[1].asString {
            case "reply":
                guard let row = self.rows.first(where: { $0.key == key }) else { return true }
                for region in row.regions {
                    if case let .message(id) = region.action { self.openReply(id); break }
                }
                return true
            case "action":
                guard arguments.count > 2, let index = arguments[2].asInt, let row = self.rows.first(where: { $0.key == key }) else { return true }
                if row.todo != nil {
                    self.toggle(row, index)
                    return true
                }
                if row.actions.indices.contains(index) {
                    self.act(row.actions[index].action, in: row)
                    return true
                }
                guard row.tiles.indices.contains(index) else { return true }
                tile = row.tiles[index].id
            case "menu":
                let hit = self.row(at: self.screen.pressedAt)
                tile = hit.flatMap { $0.row.key == key ? $0.row.tile(at: $0.local) : nil }
            default: return true
            }
            if let message = (tile ?? self.messages[key]).flatMap(self.message) { self.delegate?.history(self, menu: message, asGroup: tile == nil) }
            return true
        }
        screen.opened = { [weak self] in self?.visit($0) }
        let labels = labels
        disposables.add((combineLatest(account.postbox.peerView(id: peerId), thread?.data ?? .single(nil)) |> deliverOnMainQueue).start(next: { [weak self] view, topic in
            self?.header.title = labels.title(peerViewMainPeer(view))
            self?.header.status = labels.status(view)
            self?.header.writable = peerViewMainPeer(view).map { canSendMessagesToPeer(EnginePeer($0)) } ?? false
            self?.header.isBot = (peerViewMainPeer(view) as? TelegramUser)?.botInfo != nil
            self?.header.isCallable = ClientCalls.canCall(view, from: account.peerId)
            self?.header.attachable = peerId.namespace != Namespaces.Peer.SecretChat && (self?.place.threadId == nil || topic != nil)
            self?.header.bannedAttachments = Self.bannedAttachments(peerViewMainPeer(view))
            self?.header.isSlow = (peerViewMainPeer(view) as? TelegramChannel)?.isRestrictedBySlowmode ?? false
            self?.header.muted = (view.notificationSettings as? TelegramPeerNotificationSettings)?.isMuted ?? false
            self?.header.pinnable = Self.canPin(view, labels)
            self?.header.topics = ClientTopics.view(peerViewMainPeer(view), view.cachedData)
            if let topic {
                self?.hasTopic = true
                self?.header.enter(topic, of: peerViewMainPeer(view), settings: view.notificationSettings)
            } else if let self, self.hasTopic {
                return self.delegate?.historyRemoved(self) ?? ()
            }
            self?.header.isSeen = !labels.seen(view).isEmpty
            if isScheduled {
                self?.header.title = labels.text("Chat.Title.ScheduledMessages")
                self?.header.status = ""
            }
            self?.present()
            self?.reactions = Self.reactions(view.cachedData)
            self?.protect(view)
        }))
        let postbox = account.postbox
        disposables.add((account.peerInputActivities(peerId: place.space)
            |> mapToSignal { active in
                postbox.transaction { transaction in (transaction.getPeer(peerId), active.map { (transaction.getPeer($0.0), $0.1) }) }
            }
            |> deliverOnMainQueue).start(next: { [weak self] peer, active in
                self?.header.typing = isScheduled ? "" : labels.activity(active, group: labels.isGroup(peer))
                self?.present()
            }))
        let unread = isScheduled ? .single(0) : thread.map { $0.data |> map { Int($0?.incomingUnreadCount ?? 0) } } ?? engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peerId))
        disposables.add((unread |> deliverOnMainQueue).start(next: { [weak self] count in
            guard let self, self.unreadCount != count else { return }
            self.unreadCount = count
            if self.isAway { self.offerNewest() }
        }))
        if let connection = app.proxies?.connection {
            disposables.add(Self.shown(connection, app.sample ? .single(false) : account.stateManager.isUpdating).start(next: { [weak self] in
                self?.header.connection = Self.name($0)
                self?.present()
            }))
        }
        disposables.add(engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId).start())
        if let id = place.threadId { disposables.add(engine.peers.fetchForumChannelTopic(id: peerId, threadId: id).start()) }
        if isScheduled {
            load(planned)
            return
        }
        let hasScheduled = planned |> map { !$0.0.entries.isEmpty }
        disposables.add((account.postbox.peerView(id: peerId) |> map { (peerViewMainPeer($0) as? TelegramChannel)?.hasPermission(.sendSomething) != false } |> distinctUntilChanged
            |> mapToSignal { $0 ? hasScheduled : .single(false) } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] in
            self?.header.hasScheduled = $0
            self?.present()
        }))
        load(account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(place.location, count: Self.page))
    }

    private var planned: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> { account.viewTracker.scheduledMessagesViewForLocation(place.location) }

    static func name(_ connection: ConnectionStatus) -> String {
        switch connection {
        case let .connecting(proxy, _): return proxy == nil ? "connecting" : "connectingToProxy"
        case .updating: return "updating"
        case .waitingForNetwork: return "waitingNetwork"
        case .online: return ""
        }
    }

    static func shown(_ connection: Signal<ConnectionStatus, NoError>, _ isUpdating: Signal<Bool, NoError>) -> Signal<ConnectionStatus, NoError> {
        let network = connection |> mapToSignal { status -> Signal<ConnectionStatus, NoError> in
            if case .online = status { return .single(status) }
            return .single(status) |> delay(1, queue: .mainQueue())
        }
        let updating = isUpdating |> mapToSignal { $0 ? .single(true) |> delay(1, queue: .mainQueue()) : .single(false) }
        return combineLatest(queue: .mainQueue(), network, updating) |> map { status, isUpdating in
            guard isUpdating, case let .online(proxyAddress) = status else { return status }
            return .updating(proxyAddress: proxyAddress)
        }
    }

    deinit {
        view.dispose()
        disposables.dispose()
    }

    var authors: [PeerId] { entries.reversed().compactMap { $0.message.media.contains { $0 is TelegramMediaAction } ? nil : $0.message.author?.id } }

    func message(_ id: MessageId) -> Message? { entries.first { $0.message.id == id }?.message }

    private func album(_ id: MessageId) -> [MessageId] {
        rows.first { $0.tiles.contains { $0.id == id } }?.tiles.map(\.id) ?? []
    }

    func forwardTargets(_ id: MessageId, asGroup: Bool) -> [MessageId] {
        let group = asGroup ? album(id) : []
        let ids = group.isEmpty ? [id] : group
        return Self.canForward(ids, from: peerId, protected: media.protected.contains(peerId), lookup: message) ? ids : []
    }

    private static func reactions(_ data: CachedPeerData?) -> PeerReactionSettings? {
        guard case let .known(settings)? = (data as? CachedChannelData)?.reactionSettings ?? (data as? CachedGroupData)?.reactionSettings else { return nil }
        return settings
    }

    static func copyProtected(_ user: CachedUserData?) -> Bool {
        let flags = user?.flags ?? []
        return flags.contains(.copyProtectionEnabled) || flags.contains(.myCopyProtectionEnabled)
    }

    static func canForward(_ ids: [MessageId], from peerId: PeerId, protected: Bool, lookup: (MessageId) -> Message?) -> Bool {
        guard !protected, peerId.namespace != Namespaces.Peer.SecretChat, !ids.isEmpty else { return false }
        return ids.allSatisfy { id in
            guard id.peerId == peerId, id.namespace == Namespaces.Message.Cloud, let message = lookup(id) else { return false }
            return message.adAttribute == nil && !ClientMedia.restricted(message) && !message.containsSecretMedia
                && !message.flags.contains(.Failed) && !message.flags.contains(.Unsent)
        }
    }

    func albumPhotos(containing id: MessageId) -> [ClientItem] {
        guard peerId.namespace != Namespaces.Peer.SecretChat else { return [] }
        var seen = Set<MessageId>()
        return album(id).compactMap { target in
            guard target.peerId == peerId, seen.insert(target).inserted, let message = message(target), message.adAttribute == nil,
                  let item = media.describe(message), item.kind == .photo, !item.isGuarded, !item.isUploading, item.original != nil else { return nil }
            return item
        }
    }

    private func message(_ key: Int) -> Message? { messages[key].flatMap(message) }

    private func protect(_ view: PeerView) {
        let user = view.cachedData as? CachedUserData, active = Self.copyProtected(user)
        let stranger = peerId.namespace == Namespaces.Peer.CloudUser && peerId != account.peerId && !view.peerIsContact
        let hideLinks = user?.isSuspiciousPeer == true || (stranger && user?.peerStatusSettings == nil)
        guard media.protected.contains(peerId) != active || hideLinks != hidesIncomingLinks else { return }
        hidesIncomingLinks = hideLinks
        if active { media.protected.insert(peerId) } else { media.protected.remove(peerId) }
        layout()
        advance()
    }

    static func isBanned(_ peer: Peer?, _ right: TelegramChatBannedRightsFlags) -> Bool {
        (peer as? TelegramChannel).map { $0.hasBannedPermission(right) != nil } ?? (peer as? TelegramGroup)?.hasBannedPermission(right) ?? false
    }

    static func bannedAttachments(_ peer: Peer?) -> TelegramChatBannedRightsFlags {
        let rights: [TelegramChatBannedRightsFlags] = [.banSendPhotos, .banSendVideos, .banSendFiles]
        return TelegramChatBannedRightsFlags(rights.filter { right in
            (peer as? TelegramChannel).map { $0.hasBannedPermission(right) != nil } ?? (peer as? TelegramGroup)?.hasBannedPermission(right) ?? false
        })
    }

    private static func canPin(_ view: PeerView, _ labels: ClientLabels) -> Bool {
        switch peerViewMainPeer(view) {
        case let channel as TelegramChannel:
            return canSendMessagesToPeer(EnginePeer(channel)) && (channel.hasPermission(.pinMessages) || (!labels.isGroup(channel) && channel.hasPermission(.editAllMessages)))
        case let group as TelegramGroup: return !group.hasBannedPermission(.banPinMessages)
        default: return view.peerId == labels.account || (view.cachedData as? CachedUserData)?.canPinMessages == true
        }
    }

    private func present() { delegate?.history(self, header: header) }

    private func load(_ signal: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>) {
        loading = true
        view.set((signal |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0.0) }))
    }

    private func load(around index: MessageHistoryAnchorIndex) {
        guard !isScheduled else { return load(planned) }
        load(account.viewTracker.aroundMessageHistoryViewForLocation(place.location, index: index, anchorIndex: index, count: Self.page * 2, fixedCombinedReadStates: nil))
    }

    private func apply(_ view: MessageHistoryView) {
        loading = view.isLoading
        if view.isLoading, view.entries.isEmpty { return }
        if later != nil { list?.sticksToBottom = false }
        (entries, earlier, later, missesLater) = (view.entries, view.earlierId, view.laterId, view.holeLater)
        let isFirst = !opened && !view.isLoading
        if isFirst {
            opened = true
            if let start = view.maxReadIndex, entries.contains(where: { $0.index > start && $0.message.effectivelyIncoming(account.peerId) }) { unread = start }
        }
        for id in votes.keys where message(id).map({ poll($0)?.isVoted == true }) ?? true { votes[id] = nil }
        layout()
        advance()
        if !view.isLoading, !isScheduled { delegate?.history(self, keyboard: view.topTaggedMessages.first { $0.visibleButtonKeyboardMarkup != nil }) }
        if isFirst { present() }
    }

    func send(_ text: String, reply: MessageId?) {
        send([ClientFormattedText(text: text, entities: [])], reply: reply)
    }

    func send(_ parts: [ClientFormattedText], reply: MessageId?, at time: ClientSendTime = .now) {
        let messages: [EnqueueMessage] = parts.map(ClientFormatting.tagged).enumerated().map { index, part in
            let subject = index == 0 ? reply.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) } : nil
            let attributes: [MessageAttribute] = part.entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: part.entities)]
            return .message(text: part.text, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: place.threadId, replyToMessageId: subject, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        }
        guard !messages.isEmpty else { return }
        send(messages, at: time)
    }

    func send(_ messages: [EnqueueMessage], at time: ClientSendTime = .now) {
        let messages = messages.map { message in message.withUpdatedAttributes { $0 + time.attributes } }
        type(false)
        unread = nil
        let _ = enqueueMessages(account: account, peerId: peerId, messages: messages).start()
        newest()
    }

    func newest() {
        goal = .bottom
        if later != nil || missesLater { load(around: .upperBound) }
        loom_host_redraw()
    }

    func forward(_ ids: [MessageId], at time: ClientSendTime = .now, failed: @escaping () -> Void) {
        guard let source = ids.first?.peerId else { return }
        let check = account.postbox.transaction { transaction -> Bool in
            let user = transaction.getPeerCachedData(peerId: source) as? CachedUserData
            return Self.canForward(ids, from: source, protected: Self.copyProtected(user)) { transaction.getMessage($0) }
        }
        let _ = (check |> deliverOnMainQueue).start(next: { [weak self, account, peerId, place] allowed in
            guard allowed else { return failed() }
            let messages = ids.map { EnqueueMessage.forward(source: $0, threadId: place.threadId, grouping: ids.count > 1 ? .auto : .none, attributes: time.attributes, correlationId: nil) }
            let _ = enqueueMessages(account: account, peerId: peerId, messages: messages).start()
            guard let self else { return }
            self.newest()
        })
    }

    func type(_ active: Bool) {
        guard !isScheduled, peerId != account.peerId, active || typing != nil else { return }
        typing = active ? ClientTimer(4, repeats: false) { [weak self] in self?.type(false) } : nil
        account.updateLocalInputActivity(peerId: place.space, activity: .typingText, isPresent: active)
    }

    func reveal(_ id: MessageId) {
        goal = .message(id)
        if let known = message(id) {
            if loading { load(around: .message(known.index)) }
            loom_host_redraw()
        } else if !isScheduled {
            load(account.viewTracker.aroundIdMessageHistoryViewForLocation(place.location, count: Self.page, ignoreRelatedChats: false, messageId: id))
        }
    }

    private var bubble: ClientBubble { ClientBubble(screen: screen, labels: labels, account: account.peerId, width: width, media: media, avatars: avatars, hidesIncomingLinks: hidesIncomingLinks, votes: votes, textSize: appearance.shown.fontSize) }

    private func control(_ item: ClientItem, _ scrub: [Value]?) {
        guard item.kind != .file else { return delegate?.history(self, press: item) ?? () }
        guard let scrub else { return media.toggle(item) }
        guard scrub.count > 2, scrub[2].isTruthy, let share = scrub[1].asDouble, let player = media.player, player.key == item.key, player.message == item.message else { return }
        player.seek(share)
    }

    private func advance() {
        let rings = rows.flatMap(\.uploads).map(media.uploads.share)
        if rings != self.rings { layout() }
        self.rings = rings
        var live: [ClientItem] = rows.compactMap(\.file)
        if let player = media.player, let item = message(player.message).flatMap(media.item) {
            if item.kind == .video {
                let clock = "\(player.state) \(labels.length(player.duration - player.position))"
                if clock != self.clock { layout() }
                self.clock = clock
            } else {
                live.append(item)
            }
        }
        let bubble = bubble
        screen.show(["live": .record(LoomRecord(Dictionary(live.map { ($0.row, bubble.live($0)) }) { $1 }))])
    }

    func restyle() { layout() }

    private func layout() {
        guard width > 0 else { return }
        let bubbles = bubble
        var made: [ClientRow] = [], day = -1, marked = unread == nil
        var interactions: [String: Value] = [:]
        messages = [:]
        func append(_ index: Int, album: ClientAlbum? = nil) {
            let entry = album?.caption ?? entries[index], end = index + (album?.items.count ?? 1)
            let message = entry.message, event = labels.event(message), date = Date(timeIntervalSince1970: Double(message.timestamp))
            if event?.text.isEmpty == true { return }
            let start = Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970) / 3600
            if start != day {
                day = start
                made.append(bubbles.service(ClientEvent(isScheduled ? labels.planned(message.timestamp) : labels.heading(message.timestamp)), key: 5_000_000_000 + start, kind: "date"))
            }
            if !marked, let unread, entries[end - 1].index > unread, message.effectivelyIncoming(account.peerId) {
                marked = true
                made.append(bubbles.unread(key: Self.unreadKey))
            }
            if place.threadId == nil, index > 0, ClientTopics.separates(message, after: entries[index - 1].message),
               let row = bubbles.topic(message, key: Self.topicKey + Int(entries[index].message.stableId)) { made.append(row) }
            let key = Int(entries[index].message.stableId)
            messages[key] = message.id
            if let album {
                let videos = album.items.reduce(0) { $1.kind == .video ? $0 + 1 : $0 }
                let actions = album.items.enumerated().map { index, item in
                    let type = labels.text(item.kind == .video ? "Chat.List.Video" : "Chat.List.Photo")
                    return Value.string("\(type) \(index + 1)")
                }
                interactions[String(key)] = ["al": .string(labels.album(photos: album.items.count - videos, videos: videos)), "av": .string(labels.veiled(message)),
                                             "aa": .list(actions), "ah": "", "dx": 0, "dd": 0]
            }
            if let event, !ClientCallCard.handles(message) {
                if let icon = event.icon { media.custom(icon, message) }
                made.append(bubbles.service(event, key: key, kind: "action"))
            } else {
                var row = bubbles.row(entry, previous: index > 0 ? entries[index - 1].message : nil,
                                      next: end < entries.count ? entries[end].message : nil, album: album)
                if let todo = row.todo { interactions[String(key)] = todo.accessibility(labels) }
                if !row.actions.isEmpty, album == nil {
                    interactions[String(key)] = ["al": .string(labels.preview(message)), "av": .string(message.text), "aa": .list(row.actions.map { .string($0.title) }), "ah": "", "dx": 0, "dd": 0]
                }
                row.isOwn = !message.effectivelyIncoming(account.peerId)
                row.selectable = entries[index..<end].map(\.message).filter(ClientSelection.takes).map(\.id)
                made.append(row)
            }
        }
        for range in ChatAlbumGrid.batches(entries, joined: bubbles.inAlbum) {
            if let album = ClientAlbum(entries[range], media: media) {
                append(range.lowerBound, album: album)
            } else {
                for index in range { append(index) }
            }
        }
        if spacing > 0 { made.append(ClientRow(key: Self.spacerKey, data: .null, height: spacing)) }
        rows = made
        media.downloads.trim(made.compactMap { $0.file?.original?.resource })
        let shown = made.map { cache.row($0.key, $0.data, height: $0.height) }
        cache.trim(Set(made.map(\.key)))
        details = interactions
        screen.show(["rows": .list(shown), "ix": lit()])
        let isEmpty = !loading && made.isEmpty
        if header.isEmpty != isEmpty {
            header.isEmpty = isEmpty
            present()
        }
    }

    func mark(_ ids: Set<MessageId>?, spacing: CGFloat) {
        guard ids != selected else { return }
        if (ids == nil) != (selected == nil) {
            slide = ClientTimer(0.25, repeats: false) { [weak self] in
                guard let self else { return }
                self.slide = nil
                self.screen.show(["ix": self.lit()])
            }
        }
        selected = ids
        if spacing != self.spacing {
            self.spacing = spacing
            layout()
        } else {
            screen.show(["ix": lit()])
        }
    }

    func selectable(at point: CGPoint) -> [MessageId] {
        guard let (row, local) = row(at: point) else { return [] }
        let inside = CGPoint(x: local.x - ClientCheck.slide(row), y: local.y)
        guard let tile = row.tiles.first(where: { $0.frame.contains(inside) })?.id else { return row.selectable }
        return row.selectable.filter { $0 == tile }
    }

    func selectable(in range: ClosedRange<Int>, at point: CGPoint) -> (all: [MessageId], taken: [MessageId]) {
        let under = index(at: point)
        return (rows[range].flatMap(\.selectable), range.flatMap { $0 == under ? selectable(at: point) : rows[$0].selectable })
    }

    func index(at point: CGPoint) -> Int? { row(at: point).flatMap { index(of: $0.row.key) } }

    func index(of key: Int) -> Int? { rows.firstIndex { $0.key == key } }

    func key(at index: Int) -> Int { rows[index].key }

    func selectable(_ id: MessageId, asGroup: Bool) -> [MessageId] {
        rows.first { $0.selectable.contains(id) }?.selectable.filter { asGroup || $0 == id } ?? []
    }

    private func lit() -> Value {
        var details = details
        if selected != nil || slide != nil {
            for row in rows where !row.selectable.isEmpty {
                let marks = selected.map { ClientCheck.marks(row, $0, width: width, moves: slide != nil) } ?? ["dx": 0, "dd": 0.2]
                details[String(row.key)] = .record(LoomRecord(details[String(row.key)]?.fields?.merging(marks) { $1 } ?? marks))
            }
        }
        guard let glow, glow.step > 0 else { return .record(LoomRecord(details)) }
        let ink = screen.ink("palette.focusAnimationColor"), share = 0.32 * sin(Double.pi * Double(glow.step) / Double(Self.glowSteps))
        let color = "#" + [ink.r, ink.g, ink.b, share].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
        let fill: [String: Value] = selected == nil ? ["dx": 0, "dd": 0, "mh": .string(color)] : ["mh": .string(color)]
        var lit = details
        lit[String(glow.key)] = .record(LoomRecord(details[String(glow.key)]?.fields?.merging(fill) { $1 } ?? fill))
        return .record(LoomRecord(lit))
    }

    private static let unreadKey = 4_999_999_999
    private static let spacerKey = 4_999_999_998
    private static let topicKey = 6_000_000_000

    private lazy var list = screen.scroller

    private func top(_ list: Element) -> CGFloat { max(0, list.frame.height - rows.reduce(0) { $0 + $1.height.rounded(.up) }) - list.scrollOffset.y }

    func climb() -> Bool {
        guard earlier != nil, let list else { return false }
        list.scrollOffset.y = 0
        list.sticksToBottom = false
        loom_host_redraw()
        return true
    }

    private func settle() -> Bool {
        guard let list, !rows.isEmpty, list.contentSize.height > 0 else {
            if let list, rows.isEmpty { look(list) }
            leave(false)
            return false
        }
        let moved = pursue(list)
        if opened { screen.structuralAnimation = rowAnimation }
        look(list)
        leave(opened && (later != nil || missesLater || list.maxScrollOffset - list.scrollOffset.y >= Self.nearEnd))
        return moved
    }

    private func leave(_ away: Bool) {
        guard isAway != away else { return }
        isAway = away
        offerNewest()
    }

    private func offerNewest() { delegate?.history(self, newest: isAway ? unreadCount : nil) }

    private func pursue(_ list: Element) -> Bool {
        guard let goal, !loading || rows.count > 1 else { return false }
        func place(_ key: Int, _ share: CGFloat) -> Bool {
            guard let index = rows.firstIndex(where: { $0.key == key }) else { return false }
            let above = rows[..<index].reduce(0) { $0 + $1.height.rounded(.up) }
            let target = min(max(0, above - (list.frame.height - rows[index].height) * share), list.maxScrollOffset)
            list.scrollOffset.y = target
            list.sticksToBottom = target >= list.maxScrollOffset - 0.5
            return true
        }
        switch goal {
        case .bottom:
            guard later == nil else {
                if !loading { request(.upperBound) }
                return false
            }
            self.goal = nil
            list.scrollOffset.y = list.maxScrollOffset
            list.sticksToBottom = true
            return true
        case .unread:
            guard !loading else { return false }
            self.goal = nil
            return place(Self.unreadKey, 0.15)
        case let .message(id):
            let album = rows.first { $0.tiles.contains { $0.id == id } }
            guard let key = album?.key ?? message(id).map({ Int($0.stableId) }) else {
                if !loading { self.goal = nil }
                return false
            }
            self.goal = nil
            guard place(key, 0.5) else { return false }
            highlight(key)
            return true
        }
    }

    private func highlight(_ key: Int) {
        glow = (key, 0, ClientTimer(1 / Double(Self.glowSteps), repeats: true) { [weak self] in
            guard let self, let step = glow?.step else { return }
            if step + 1 < Self.glowSteps { glow?.step += 1 } else { glow = nil }
            screen.show(["ix": lit()])
        })
    }

    private func look(_ list: Element) {
        var y = top(list), last: MessageId?, reachesEnd = later == nil
        for row in rows {
            y += row.height.rounded(.up)
            if y > list.frame.height + 8 {
                reachesEnd = false
                break
            }
            last = row.tiles.last?.id ?? messages[row.key] ?? last
        }
        guard !isScheduled else { return }
        if let index = reachesEnd ? entries.last?.index : entries.last(where: { $0.message.id == last })?.index { markRead(index) }
        guard !loading else { return }
        if earlier != nil, list.scrollOffset.y < 600, let first = entries.first?.index {
            request(.message(first))
        } else if later != nil, list.maxScrollOffset - list.scrollOffset.y < 600, let last = entries.last?.index {
            request(.message(last))
        }
    }

    private func request(_ index: MessageHistoryAnchorIndex) {
        loading = true
        DispatchQueue.main.async { [weak self] in self?.load(around: index) }
    }

    private func markRead(_ index: MessageIndex) {
        guard !isQuiet, presence.isUsed, let last = entries.last(where: { $0.index <= index && $0.message.effectivelyIncoming(account.peerId) })?.index, read.map({ $0 < last }) ?? true else { return }
        read = last
        if let thread { return thread.read(last) }
        let _ = engine.messages.applyMaxReadIndexInteractively(index: last).start()
    }

    private func row(at point: CGPoint) -> (row: ClientRow, local: CGPoint)? {
        guard let list else { return nil }
        var y = top(list)
        for row in rows {
            let height = row.height.rounded(.up)
            if point.y >= y, point.y < y + height { return (row, CGPoint(x: point.x, y: point.y - y)) }
            y += height
        }
        return nil
    }

    private func openReply(_ id: MessageId) {
        let topic = place.threadId.map { topic in entries.lazy.compactMap { $0.message.associatedMessages[id]?.threadId }.first ?? topic }
        !isScheduled && id.peerId == peerId && topic == place.threadId ? reveal(id) : delegate?.history(self, show: id)
    }

    private func tap(_ point: CGPoint) {
        guard let (row, local) = row(at: point), let region = row.regions.first(where: { $0.frame.contains(local) }) else { return }
        act(region.action, in: row)
    }

    private func act(_ action: ClientRegion.Action, in row: ClientRow) {
        switch action {
        case .call: delegate?.historyCalls(self, messages[row.key].flatMap(message))
        case let .message(id): openReply(id)
        case let .peer(id): delegate?.history(self, open: id)
        case let .topic(id): delegate?.history(self, enter: id)
        case let .play(item): media.toggle(item)
        case let .press(item): delegate?.history(self, press: item)
        case let .todo(index): toggle(row, index)
        case let .button(id, button): if let message = message(id) { delegate?.history(self, press: button, in: message) }
        case let .vote(id, answer):
            guard let message = message(id), let poll = poll(message) else { return }
            switch poll.tap(answer) {
            case .none, .results: break
            case .wait: delegate?.history(self, wait: poll.poll)
            case let .pick(picked):
                votes[id] = ChatPollRules.Vote(picked: picked)
                layout()
            case let .send(picked): vote(picked, in: message)
            }
        case let .submit(id):
            guard let message = message(id), let poll = poll(message) else { return }
            if poll.canSend { vote(poll.vote.picked, in: message) } else if poll.showsVoters { delegate?.history(self, voters: id) }
        }
    }

    private func poll(_ message: Message) -> ChatPollRules? {
        guard message.id.namespace == Namespaces.Message.Cloud else { return nil }
        return message.media.lazy.compactMap { $0 as? TelegramMediaPoll }.first.map { ChatPollRules($0, vote: votes[message.id] ?? ChatPollRules.Vote()) }
    }

    private func vote(_ answers: [Data], in message: Message) {
        votes[message.id] = ChatPollRules.Vote(picked: answers, isSending: true)
        layout()
        delegate?.history(self, vote: answers, in: message) { [weak self] in
            self?.votes[message.id] = nil
            self?.layout()
        }
    }

    private func toggle(_ row: ClientRow, _ index: Int) {
        guard let id = messages[row.key], let todo = row.todo, todo.items.indices.contains(index) else { return }
        delegate?.history(self, toggle: todo.items[index], in: id)
    }

    private func visit(_ link: String) {
        if let id = ClientLink.message(link) {
            openReply(id)
        } else if link.hasPrefix(ClientLink.command) {
            delegate?.history(self, command: String(link.dropFirst(ClientLink.command.count)))
        } else {
            delegate?.history(self, visit: link)
        }
    }
}

extension Screen {
    var scroller: Element? {
        var found = root.kind == .scroll ? root : nil
        root.forEachDescendant { if found == nil, $0.kind == .scroll { found = $0 } }
        return found
    }
}

final class ClientRows {
    private var rows: [Int: (value: Value, revision: Int)] = [:]

    func value(_ key: Int) -> Value { rows[key]?.value ?? .null }

    func row(_ key: Int, _ value: Value, height: CGFloat) -> Value {
        let old = rows[key]
        let revision = old.map { $0.value == value ? $0.revision : $0.revision + 1 } ?? 0
        rows[key] = (value, revision)
        return ["k": .int(key), "r": .int(revision), "h": .int(Int(height.rounded(.up)))]
    }

    func trim(_ keys: Set<Int>) { rows = rows.filter { keys.contains($0.key) } }
}
