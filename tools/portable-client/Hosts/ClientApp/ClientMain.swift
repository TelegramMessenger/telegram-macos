import ChatPollRules
import ClientDownloads
import ClientSession
import ClientUploads
import Foundation
import LoomCore
import PlatformServices
import Postbox
import Strings
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientMain {
    struct Draft {
        private var composed = Updated_ChatTextInputState()
        var cached: (stored: ClientStoredDraft?, input: Updated_ChatTextInputState)?
        var reply: (id: MessageId, author: String, preview: String)?
        var forward: [MessageId] = []
        private(set) var editSession = UUID()
        var edit: (id: MessageId, preview: String, input: Updated_ChatTextInputState)? { didSet { if edit?.id != oldValue?.id { editSession = UUID() } } }

        var input: Updated_ChatTextInputState {
            get { edit?.input ?? composed }
            set {
                if edit != nil { edit?.input = newValue } else { composed = newValue }
            }
        }

        var stored: ClientStoredDraft? {
            ClientDraftSync.normalized(text: composed.string, entities: composed.textInputState().messageTextEntities([]), reply: reply?.id)
        }

        mutating func write(_ text: String) {
            let whole = composed.string.isEmpty ? text : composed.string + "\n" + text
            composed = Updated_ChatTextInputState(string: whole, attributes: composed.attributes)
        }

        var forwarding: Bool { edit == nil && !forward.isEmpty }

        mutating func closeQuote() {
            if edit != nil { edit = nil } else { reply = nil; forward = [] }
        }

        @discardableResult
        mutating func finishEdit(session: UUID, input: Updated_ChatTextInputState) -> Bool {
            guard edit != nil, editSession == session, self.input.formatted == input.formatted else { return false }
            edit = nil
            return true
        }
    }

    struct PendingEdits {
        private var requests: [MessageId: UUID] = [:]

        mutating func begin(_ id: MessageId) -> UUID? {
            guard requests[id] == nil else { return nil }
            let request = UUID()
            requests[id] = request
            return request
        }

        mutating func resolve(_ id: MessageId, _ request: UUID, _ result: RequestEditMessageResult) -> Bool? {
            guard requests[id] == request, case let .done(applied) = result else { return nil }
            requests.removeValue(forKey: id)
            return applied
        }
    }

    let account: Account
    let engine: TelegramEngine
    let labels: ClientLabels
    let menus: ClientMenus
    unowned let app: ClientApp
    private let avatars: ClientAvatars
    let media: ClientMedia
    let pages: ClientPages
    let calls: ClientCalls
    private(set) var chats: ClientChats?
    private var search: ClientSearch?
    private var seek: ClientChatSearch?
    private(set) var history: ClientHistory?
    private var header = ClientChatHeader()
    private var showingDraft = false
    private var drafts: [PeerAndThreadId: Draft] = [:]
    private var later: [PeerAndThreadId: Draft] = [:]
    private var pendingEdits = PendingEdits()
    private var forwarding: [MessageId] = []
    private var sharing: (text: String, replaces: Bool)?
    private var arriving: [String] = []
    private var parameter: String?
    private var isStarted = false
    private var pendingTasks: ClientTodo.Pending = .init()
    private var limits = EngineConfiguration.UserLimits.defaultValue
    private let attachments: Attachments
    private var staged: [Int64] = []
    private let resolving = MetaDisposable()
    private let exporting = MetaDisposable()
    private let routing = MetaDisposable()
    private let facts = MetaDisposable()
    private let limiting = MetaDisposable()
    private let countries = MetaDisposable()
    private let draftWatch = MetaDisposable()
    private let draftReplyLookup = MetaDisposable()
    lazy var draftStore = ClientDraftStore(engine: engine)
    private(set) lazy var composer = ClientComposer(write: { [weak self] in self?.app.window?.write($0, to: ClientComposer.field) }, changed: { [weak self] in self?.keepDraft() })
    let answering = MetaDisposable()
    private let offering = MetaDisposable()
    private var available: AvailableReactions?
    private var isPremium = false
    var keyboard: ClientReplyKeyboard?
    var selection: ClientSelection?
    let deleting = MetaDisposable()
    private(set) var suggestions: ClientSuggestions?
    private var tabs: ClientTopicTabs?
    private lazy var saver: FileSaver = {
        let saver = FileSaver(media.downloads) { [weak self] in self?.saved($0) }
        saver.finished = { [weak self] in self?.remember($0) }
        return saver
    }()

    init(_ app: ClientApp, account: Account) throws {
        self.app = app
        self.account = account
        engine = TelegramEngine(account: account)
        labels = ClientLabels(app.strings, events: app.events, account: account.peerId)
        menus = ClientMenus(app)
        let pictures = ClientPictures(account)
        avatars = ClientAvatars(labels, pictures: pictures)
        media = ClientMedia(account, engine: engine, pictures: pictures)
        attachments = Attachments(account.postbox.mediaBox)
        pages = ClientPages(app, account: ClientAccount(account, accounts: app.session.accounts, labels: labels, avatars: avatars, sample: app.sample, proxy: app.proxies?.summary ?? .single(.null), manager: app.session.manager, appearance: app.appearance), labels: labels, avatars: avatars)
        calls = ClientCalls(app, account: account, labels: labels, avatars: avatars)
        calls.openProfile = { [weak self] in self?.calls.hide(); self?.pages.profile($0) }
        calls.unavailable = { [weak self] in self?.pages.unavailable() }
        calls.began = { [unowned app, media] in app.sheet.close(); media.stop() }
        pages.account.registerSticker = { [media] in media.sticker($0) }
        pages.emoji = { [media] in media.draw($0, $1, $2, on: $3) || media.custom($0, $1, $2, on: $3) }
        pages.call = { [weak self] in self?.calls.place($0) }
        pages.preview = { [unowned app, labels, media, avatars] in
            try ClientAppearancePreview(app) {
                ClientBubble(screen: $0, labels: labels, account: PeerId(0), width: $1, media: media, avatars: avatars, textSize: app.appearance.shown.fontSize)
            }
        }
        pages.chat = { [weak self] in self?.open($0) }
        pages.reveal = { [weak self] id in
            guard let self else { return }
            guard id.peerId == self.account.peerId else { return self.reveal(id) }
            guard let place = self.place, place.peerId == id.peerId, place.threadId == nil else { return }
            self.open(place, message: id)
        }
        pages.photos = attachments
        pages.folder = { [weak self] id in
            self?.leaveSearch()
            self?.pages.leaveSettings()
            self?.chats?.enter(.folder(id))
        }
        pages.topic = { [weak self] in self?.open($0) }
        pages.icon = { [weak self] in self?.chats?.topics.draw($0, $1, $2, on: $3) == true }
        pages.media = media
        pages.play = { [media] in media.item($0).map(media.toggle) }
        pages.resume = { [media] in media.resume($0) }
        pages.sound = media.sound
        pages.leave = { [weak self] id in self?.chat(id) { self?.perform("leave", id, $0) } }
        let chats = try ClientChats(app, client: pages.account, media: media, avatars: avatars, open: { [weak self] in $1 ? self?.open($0.peerId) : self?.open($0) }, menu: { [weak self] in self?.rowMenu($0) })
        self.chats = chats
        connect(chats)
        attachments.changed = { [weak self] in if $0 == self?.shelf { self?.showFiles() } }
        attachments.refused = { [weak self] in self?.refused($0, $1) }
        let data = engine.data
        limiting.set((data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
            |> mapToSignal { data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: $0?.isPremium == true)) }
            |> deliverOnMainQueue).start(next: { [weak self] limits in
                self?.limits = limits
                self?.isPremium = limits.maxReactionsPerMessage > EngineConfiguration.UserLimits.defaultValue.maxReactionsPerMessage
                self?.attachments.maximumBytes = Int64(limits.maxUploadFileParts) << 19
            }))
        countries.set((engine.localization.getCountriesList(accountManager: app.session.manager, langCode: SystemLanguage.current.code)
            |> deliverOnMainQueue).start(next: { if !$0.isEmpty { ClientPhone.countries = $0 } }))
        app.art = { [weak self] in self?.thumbnail($0, $1, $2) ?? false }
        app.window?.editors[ClientComposer.field] = composer
        let suggestions = try ClientSuggestions(app, account: account, engine: engine, media: media, avatars: avatars, settings: { [weak pages] in pages?.account.setting($0) }, actions: ClientSuggestions.Actions(
            authors: { [weak self] in self?.history?.authors ?? [] }, replace: { [weak self] in self?.replaceDraft($0) }, command: { [weak self] in self?.post($0) }, sticker: { [weak self] in self?.post($0, silent: $1) }))
        self.suggestions = suggestions
        app.place(suggestions.screen, ClientSuggestions.name)
        composer.edited = { [weak self] in self?.suggest() }
        composer.taken = { [weak self] in self?.suggestions?.key($0) == true }
        offering.set((engine.stickers.availableReactions() |> deliverOnMainQueue).start(next: { [weak self] in self?.available = $0 }))
        app.place(chats.screen, "chats")
        try pages.placeCompose()
        app.show(["stage": "main"])
        if app.sample { ClientSample.arrange(engine) }
    }

    deinit {
        shutdown()
    }

    func shutdown() {
        pendingEdits = PendingEdits()
        draftStore.flush()
        draftWatch.dispose()
        draftReplyLookup.dispose()
        history?.type(false)
        calls.shutdown()
        media.stop()
        resolving.dispose()
        exporting.dispose()
        routing.dispose()
        facts.dispose()
        limiting.dispose()
        countries.dispose()
        answering.dispose()
        offering.dispose()
        deleting.dispose()
    }

    private var place: PeerAndThreadId? { history?.place }
    private var peerId: PeerId? { place?.peerId }

    func persistDraft() {
        guard let place, !isScheduled else { return }
        drafts[place]?.cached = nil
        draftStore.schedule(place: place, draft: drafts[place]?.stored)
    }

    private func adoptReply(_ replyId: MessageId, for place: PeerAndThreadId) {
        let message = history?.message(replyId)
        drafts[place, default: Draft()].reply = (replyId, labels.person(message?.author), message.map(labels.preview) ?? "")
        guard message == nil else { return }
        let lookup: Signal<Message?, NoError> = account.postbox.transaction { $0.getMessage(replyId) }
        draftReplyLookup.set((lookup |> deliverOnMainQueue).start(next: { [weak self] message in
            guard let self, let message, self.place == place, self.drafts[place]?.reply?.id == replyId else { return }
            self.drafts[place]?.reply = (replyId, self.labels.person(message.author), self.labels.preview(message))
            self.showDraft()
        }))
    }

    private func observeDraft(_ stored: ClientStoredDraft?, for place: PeerAndThreadId) {
        guard self.place == place else { return }
        let local = drafts[place] ?? Draft()
        drafts[place]?.cached = nil
        if let stored, !draftStore.hasChanges(place), local.edit == nil, local.input.string.isEmpty {
            let original = local.cached.flatMap { $0.stored == stored ? $0.input : nil }
            drafts[place, default: Draft()].input = original ?? Updated_ChatTextInputState(string: stored.text, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: stored.entities)))
            if drafts[place]?.reply == nil, let replyId = stored.reply { adoptReply(replyId, for: place) }
        } else if arriving.isEmpty { return }
        if !arriving.isEmpty {
            arriving.forEach { drafts[place, default: Draft()].write($0) }
            arriving = []
            persistDraft()
        }
        showDraft()
    }

    private func watchDraft(for place: PeerAndThreadId, replacing: Bool) {
        draftReplyLookup.set(nil)
        if place.threadId == nil {
            if !replacing, let local = drafts[place], local.edit == nil, !draftStore.hasChanges(place) {
                if !local.input.string.isEmpty { drafts[place]?.cached = (local.stored, local.input) }
                drafts[place]?.input = Updated_ChatTextInputState()
                drafts[place]?.reply = nil
            }
            let key: PostboxViewKey = .chatInterfaceState(peerId: place.peerId)
            draftWatch.set((account.postbox.combinedView(keys: [key]) |> deliverOnMainQueue).start(next: { [weak self] views in
                let stored = ClientDraftSync.decode((views.views[key] as? ChatInterfaceStateView)?.value)
                self?.observeDraft(stored, for: place)
            }))
        } else {
            draftWatch.set((engine.peers.getOpaqueChatInterfaceState(peerId: place.peerId, threadId: place.threadId) |> deliverOnMainQueue).start(next: { [weak self] state in
                self?.observeDraft(ClientDraftSync.decode(state?.synchronizeableInputState), for: place)
            }))
        }
    }

    func stopFollowing() { resolving.set(nil) }

    func follow(_ target: ClientRoute.Target, message: Int32?, action: ClientRoute.Action? = nil) {
        let found: Signal<EnginePeer?, NoError>, missing: String
        switch target {
        case let .peer(id): (found, missing) = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)), id.namespace == Namespaces.Peer.CloudUser ? "Alert.UserDoesntExists" : "Alert.PrivateChannel.AccessError")
        case let .phone(number): (found, missing) = (engine.peers.resolvePeerByPhone(phone: number), "Alert.UserDoesntExists")
        case let .name(name):
            missing = "Alert.UserDoesntExists"
            found = engine.peers.resolvePeerByName(name: name, referrer: nil) |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                if case let .result(peer) = result { return .single(peer) }
                return .complete()
            }
        }
        resolving.set((found |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let peer else { return self?.notice(missing) ?? () }
            if action == .profile {
                self?.pages.clear()
                self?.pages.profile(peer.id)
                return
            }
            guard let message else { return self?.open(peer.id, action: action) ?? () }
            self?.reveal(MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: message), action: action)
        }))
    }

    func share(_ text: String, replaces: Bool = false) {
        leaveSearch()
        pages.leaveSettings()
        carry([], text: text, replaces: replaces)
    }

    func carry(_ messages: [MessageId], preview: String = "", text: String? = nil, replaces: Bool = false) {
        (forwarding, sharing) = (messages, text.map { ($0, replaces) })
        app.show(["forwarding": .string(Self.line(preview)), "sharing": .string(Self.line(text ?? ""))])
    }

    private static func line(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: " ") }

    private var offersStart: Bool {
        guard let place, header.isBot, header.writable, place.threadId == nil, !isScheduled else { return false }
        return parameter != nil || header.isEmpty && !isStarted
    }

    private func startBot() {
        guard let peerId, offersStart else { return }
        let start = engine.messages.requestStartBot(botPeerId: peerId, payload: app.sample ? nil : parameter), privacy = engine.privacy
        (parameter, isStarted) = (nil, true)
        showHeader()
        app.focus("draft")
        let _ = (account.postbox.transaction { ($0.getPeerCachedData(peerId: peerId) as? CachedUserData)?.isBlocked == true } |> mapToSignal { isBlocked -> Signal<Never, NoError> in
            let start = start |> ignoreValues
            return isBlocked ? privacy.requestUpdatePeerIsBlocked(peerId: peerId, isBlocked: false) |> ignoreValues |> then(start) : start
        }).start()
    }

    func addFolder(_ slug: String) { pages.account.folders.sharing.join(slug) }

    func join(_ hash: String) {
        resolving.set((pages.account.joining.invitation(hash) |> deliverOnMainQueue).start(next: { [weak self] invitation in
            guard let self else { return }
            switch invitation {
            case let .chat(id): open(id)
            case .expired: notice("Link.Expired")
            case .paid: app.refuse()
            case let .sheet(invite): show(invite, hash)
            }
        }, error: { [weak self] in self?.notice($0 == .flood ? "JoinLink.FloodError" : "UnknownError") }))
    }

    private func show(_ invite: ClientInvite, _ hash: String) {
        invite.people.forEach { _ = avatars.name($0) }
        let style = invite.asks ? ClientSheet.Style(title: invite.state["name"]?.asString ?? "", button: labels.text("RequestJoin.Button")) : ClientSheet.Style(width: 300, button: labels.text("JoinLink.Join"))
        app.sheet.show(invite.asks ? "invite.requestJoin" : "invite.joinPreview", invite.state.merging(["hash": .string(hash)]) { $1 }, style, backend: pages.account, draw: avatars.draw) { [weak self] result in
            switch result.fields?["status"]?.asString {
            case "joined": if let id = result.fields?["peer"]?.asString.flatMap(Int64.init).map(PeerId.init) { self?.open(id) }
            case "webView": self?.app.refuse()
            case "tooMuchJoined": self?.notice("Join.ChannelsTooMuch")
            default: break
            }
        }
    }

    private func connect(_ chats: ClientChats) { chats.command = { [weak self] in self?.perform($1, inForum: $0) } }

    private func perform(_ action: String, inForum id: PeerId) {
        switch action {
        case "forumNewTopic": pages.createTopic(in: id)
        case "forumInfo": pages.profile(id)
        case "manage": facts.set((account.postbox.transaction { $0.getPeer(id) } |> deliverOnMainQueue).start(next: { [weak self] in if let peer = $0 { self?.pages.edit(peer) } }))
        case "join": let _ = engine.peers.joinChannel(peerId: id, hash: nil).start()
        case "leave": pages.leave(id)
        case "disable": let _ = (pages.account.topics.store.setForum(id, false, tabs: true, sidebar: false) |> deliverOnMainQueue).start(error: { [weak self] _ in self?.failed() })
        default: break
        }
    }

    func draft(_ change: (inout Draft) -> Void) {
        guard let place else { return }
        change(&drafts[place, default: Draft()])
        showDraft()
    }

    func open(_ peerId: PeerId, message: Message? = nil, action: ClientRoute.Action? = nil) {
        guard let chats else { return }
        routing.set((chats.topics.route(peerId, message) |> deliverOnMainQueue).start(next: { [weak self] route in
            guard let self else { return }
            switch route {
            case let .chat(place): self.open(place, message: message?.id, action: action)
            case .topics:
                if case let .write(text) = action { self.carry([], text: text) }
                self.leaveSearch()
                self.pages.leaveSettings()
                self.pages.leaveContacts()
                self.chats?.enter(.forum(peerId))
            }
        }))
    }

    private func reveal(_ id: MessageId, from place: PeerAndThreadId? = nil, action: ClientRoute.Action? = nil) {
        routing.set((account.postbox.transaction { $0.getMessage(id) } |> deliverOnMainQueue).start(next: { [weak self] message in
            guard let message else { self?.open(place ?? PeerAndThreadId(peerId: id.peerId, threadId: nil), message: id, action: action); return }
            self?.open(id.peerId, message: message, action: action)
        }))
    }

    func open(_ place: PeerAndThreadId, message: MessageId? = nil, action: ClientRoute.Action? = nil) {
        routing.set(nil)
        leaveScheduled()
        if !forwarding.isEmpty {
            drafts[place, default: Draft()].forward = forwarding
            drafts[place]?.edit = nil
        }
        let isShown = self.place == place, replacement = sharing.flatMap { $0.replaces ? $0.text : nil }
        var added = sharing.flatMap { $0.replaces ? nil : [$0.text] } ?? []
        if let replacement {
            drafts[place, default: Draft()].edit = nil
            drafts[place]?.input = Updated_ChatTextInputState(string: replacement, selectionRange: replacement.utf16.count ..< replacement.utf16.count)
        }
        if !isShown || sharing != nil || !forwarding.isEmpty { endSelection() }
        if sharing != nil || !forwarding.isEmpty { carry([]) }
        parameter = nil
        switch action {
        case let .write(text): added.append(text)
        case let .start(value): parameter = value
        case .profile, nil: break
        }
        if isShown, arriving.isEmpty {
            added.forEach { drafts[place, default: Draft()].write($0) }
        } else {
            arriving = isShown ? arriving + added : added
        }
        pages.clear()
        if !isShown {
            if let previous = self.place { draftStore.flush(place: previous) }
            if tabs?.peerId != place.peerId { showTabs(false) }
            isStarted = false
            guard enter(place) else { return }
            chats?.select(place)
            watchDraft(for: place, replacing: replacement != nil)
            pages.location.set(.single(["peer": .string(String(place.peerId.toInt64())), "thread": .bool(place.threadId != nil)]))
            showFiles()
        }
        showDraft()
        if replacement != nil || isShown && !added.isEmpty { persistDraft() }
        showHeader()
        if let message { history?.reveal(message) }
        app.focus("draft")
    }

    private var isScheduled: Bool { history?.isScheduled == true }

    private var shelf: PeerAndThreadId? { place.map { isScheduled ? Self.shelf(planned: $0) : $0 } }

    private static func shelf(planned place: PeerAndThreadId) -> PeerAndThreadId { PeerAndThreadId(peerId: place.peerId, threadId: ~(place.threadId ?? 0)) }

    private func keepsPlans(_ place: PeerAndThreadId) -> Bool {
        later[place].map { $0.edit == nil && !$0.input.string.isEmpty } == true || !attachments.items(Self.shelf(planned: place)).isEmpty
    }

    private func enter(_ place: PeerAndThreadId, isScheduled: Bool = false) -> Bool {
        history?.type(false)
        media.stop()
        do {
            header = ClientChatHeader()
            seek = nil
            keyboard = nil
            app.show(["keyboard": .null])
            guard let topics = chats?.topics else { return false }
            let made = try ClientHistory(app, account: account, place: place, isScheduled: isScheduled, media: media, avatars: avatars, topics: topics, delegate: self)
            history = made
            tabs?.select(place.threadId)
            app.place(made.screen, "history")
            app.show(["newest": .null])
            return true
        } catch {
            Log.warn("\(error)")
            return false
        }
    }

    private func showScheduled() {
        guard let place, !isScheduled else { return }
        routing.set(nil)
        endSelection()
        draftStore.flush(place: place)
        guard enter(place, isScheduled: true) else { return }
        draftWatch.set(nil)
        drafts[place] = later.removeValue(forKey: place)
        showFiles()
        showDraft()
        showHeader()
        app.focus("draft")
    }

    private func leaveScheduled() {
        guard let place, isScheduled else { return }
        history = nil
        later[place] = drafts.removeValue(forKey: place)
    }

    private func pickTime(_ done: @escaping (ClientSendTime) -> Void) {
        guard let place else { return }
        pages.schedule(place.peerId, isSeen: header.isSeen) { [weak self] in if self?.place == place { done($0) } }
    }

    private func sendMenu() {
        guard let place, let shelf else { return }
        let draft = drafts[place] ?? Draft()
        guard draft.edit == nil else { return }
        let hasText = !draft.input.formatted.text.isEmpty
        guard hasText || draft.forwarding || !attachments.items(shelf).isEmpty else { return }
        let facts: [String: Value] = ["effect": false, "send": true, "live": false, "transcriber": false, "recording": false, "shortcut": "", "mode": isScheduled ? "scheduled" : place.threadId == nil ? "history" : "thread",
                                      "secret": .bool(place.peerId.namespace == Namespaces.Peer.SecretChat), "paid": false, "isSelf": .bool(place.peerId == account.peerId), "whenOnline": .bool(header.isSeen), "hasText": .bool(hasText)]
        app.choose(menus.items("chat.input.send.menu", facts, supported: ["silent", "online", "schedule"], handler: "rows")) { [weak self] pick in
            guard let self, self.place == place else { return }
            switch pick.asString {
            case "silent": self.submit(.silent)
            case "online": self.submit(.online)
            case "schedule": self.pickTime { [weak self] in self?.submit($0) }
            default: break
            }
        }
    }

    private func showDraft() {
        let draft = place.flatMap { drafts[$0] } ?? Draft()
        func quote(_ title: String, _ text: String, _ icon: String) -> Value {
            ["title": .string(title), "text": .string(text.replacingOccurrences(of: "\n", with: " ")), "icon": .string(icon), "forward": .bool(draft.forwarding), "edit": .bool(draft.edit != nil)]
        }
        let accessory: Value
        if let edit = draft.edit {
            accessory = quote(labels.text("Chat.Input.Accessory.EditMessage"), edit.preview, "theme:Icon_EditImageFontArrow:accent")
        } else if let reply = draft.reply {
            accessory = quote(reply.author, reply.preview, "theme:Icon_RichText_QuoteOpen:accent")
        } else if draft.forwarding {
            accessory = quote(labels.text("Message.Context.Forward"), labels.text("Messages.ForwardHeader"), "theme:Icon_MessageActionPanelForward:accent")
        } else {
            accessory = .null
        }
        showingDraft = true
        defer { showingDraft = false }
        composer.show(draft.input)
        app.show(["draft": .string(draft.input.string), "quote": accessory])
        suggest()
    }

    private func suggest() {
        let isOpen = header.writable && !header.isClosed, area = history?.screen.size ?? .zero
        suggestions?.show(composer.input, in: isOpen ? place : nil, isEditing: place.flatMap { drafts[$0]?.edit } != nil, area: area)
    }

    private func replaceDraft(_ input: Updated_ChatTextInputState) {
        composer.replace(input)
        app.show(["draft": .string(composer.input.string)])
        app.focus(ClientComposer.field)
    }

    func suggests(_ key: String) -> Bool {
        guard key == "tab" || key == "escape", app.window?.editing == true, ["menu", "dialog", "modal"].allSatisfy({ app.window?.value($0) == .null }) else { return false }
        return suggestions?.key(key) == true
    }

    private func timed(_ send: @escaping (PeerAndThreadId, ClientHistory, ClientSendTime) -> Void) {
        guard let place, let history else { return }
        func post(_ time: ClientSendTime) {
            guard self.history === history else { return }
            send(place, history, time)
            if !isScheduled { draftStore.save(place, nil) }
            drafts[place] = nil
            showDraft()
        }
        isScheduled ? pickTime(post) : post(.now)
    }

    private func post(_ command: String) {
        timed { [weak self] place, history, time in history.send([ClientFormattedText(text: command, entities: [])], reply: self?.drafts[place]?.reply?.id, at: time) }
    }

    private func post(_ file: TelegramMediaFile, silent: Bool) {
        timed { [weak self] place, history, time in
            let subject = self?.drafts[place]?.reply.map { EngineMessageReplySubject(messageId: $0.id, quote: nil, innerSubject: nil) }
            history.send([.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: place.threadId,
                                   replyToMessageId: subject, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])], at: time.silenced(silent))
        }
    }

    private func keepDraft() {
        guard let place, !showingDraft else { return }
        drafts[place, default: Draft()].input = composer.input
        if drafts[place]?.edit == nil { persistDraft() }
    }

    private func showFiles() {
        let files = shelf.map(attachments.items) ?? [], ids = files.map(\.id)
        if let last = ids.last, !staged.contains(last) { app.show(["attachedLast": .string(String(last))]) } else if ids.count < staged.count { app.show(["attachedLast": ""]) }
        staged = ids
        app.show(["attached": .list(files.map { item in
            ["id": .string(String(item.id)), "name": .string(item.name), "info": .string(item.ready.map { String.prettySized(with: $0.bytes) } ?? ""), "ready": .bool(item.ready != nil), "photo": .bool(item.ready?.preview != nil)]
        })])
    }

    private func thumbnail(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard name.hasPrefix(Self.thumbnail), let shelf, let made = attachments.items(shelf).first(where: { String($0.id) == name.dropFirst(Self.thumbnail.count) })?.ready, made.preview != nil else { return false }
        media.picture(attachments.previewFile(made))?.fill(canvas, rect)
        return true
    }

    private static let thumbnail = "client-attached:"

    private func attach(_ add: (PeerAndThreadId) -> Void) {
        guard let place, let shelf, header.canAttach(offersStart: offersStart) else { return }
        guard drafts[place]?.edit == nil else { return notice("Chat.Edit.Attach.Error") }
        add(shelf)
    }

    func attach(files: [URL]) { attach { attachments.add(files, to: $0, asPhotos: true) } }
    func attach(picture: @escaping () -> Data?) { attach { attachments.add(picture: picture, to: $0) } }

    private func choose(for shelf: PeerAndThreadId) {
        guard let place else { return }
        offerAttachments(to: place, isScheduled: isScheduled) { [weak self] in self?.attachments.choose(for: shelf, asPhotos: $0) }
    }

    private func refused(_ reason: Attachments.Refusal, _ place: PeerAndThreadId) {
        switch reason {
        case .noPicker: notice("Chat.DropTitle")
        case let .unreadable(name): notice("AIAssistant.ChatContents.CouldNotReadFile", name)
        case let .notAPhoto(file):
            app.ask(ClientDialog(title: file.lastPathComponent, text: labels.text("PreviewSender.SendAsFile"), ok: labels.text("PreviewSender.Dialog.File"))) { [weak self] in
                if $0 == "ok" { self?.attachments.add([file], to: place, asPhotos: false) }
                self?.attachments.drop(file)
            }
        case let .tooLarge(limit): notice("App.MaxFileSizeNew", String.prettySized(with: limit))
        case let .failed(error): notice("ReadingActions.SaveFailed", error)
        }
    }

    private func obstacle(_ caption: String, _ place: PeerAndThreadId, waits: Bool) -> String? {
        let files = shelf.map(attachments.items)?.compactMap(\.ready) ?? []
        if files.isEmpty { return nil }
        if waits, Attachments.exceedsSlowMode(files, forwards: drafts[place]?.forward.count ?? 0) { return labels.text("SlowMode.Multiple.Error") }
        if caption.utf16.count > Int(limits.maxCaptionLength) { return labels.text("Premium.Limit.Locked.Caption.Info", String(limits.maxCaptionLength)).replacingOccurrences(of: "**", with: "") }
        let denied = header.bannedAttachments.intersection(TelegramChatBannedRightsFlags(files.map(\.restriction)))
        if denied.contains(.banSendPhotos) { return labels.text("Channel.Persmission.Denied.SendPhoto.DefaultRestrictedText") }
        if denied.contains(.banSendVideos) { return labels.text("Channel.Persmission.Denied.SendVideo.DefaultRestrictedText") }
        if denied.contains(.banSendFiles) { return labels.text("Channel.Persmission.Denied.SendFile.DefaultRestrictedText") }
        return nil
    }

    func handle(_ name: String, _ arguments: [Value]) -> Bool {
        let value = arguments.first?.asString ?? ""
        switch name {
        case "send": submit()
        case "sendMenu": sendMenu()
        case "scheduledOpened": showScheduled()
        case "scheduledClosed": if let place { open(place) }
        case "found": find(value)
        case "searchClosed": search = nil
        case "attach": attach(choose)
        case "dropped": attach(files: (arguments.first?.asList ?? []).compactMap { $0.asString.map { URL(fileURLWithPath: $0) } })
        case "fieldSettings":
            app.choose(menus.fieldSettings(findsDates: ClientComposer.findsDates)) { if $0.asString == ClientComposer.dateToggle { ClientComposer.findsDates.toggle() } }
        case "fileRemoved": if let shelf, let id = Int64(value) { attachments.remove(id, from: shelf) }
        case "typing":
            keepDraft()
            history?.type(!value.isEmpty)
        case "quoteClosed":
            let editing = place.flatMap { drafts[$0]?.edit } != nil
            draft { $0.closeQuote() }
            if !editing { persistDraft() }
        case "forwardClosed": carry([])
        case "startBot": startBot()
        case "newest": history?.newest()
        case "keyboardToggle": keyboard?.toggle()
        case "chatInfo":
            if let place, !isScheduled { pages.profile(place.peerId, topic: place.threadId, savedMedia: place.peerId == account.peerId && place.threadId == nil) }
        case "chatMenu", "clusterMenu": chatMenu()
        case "search": seekMessages()
        case "seekClosed": seek = nil
        case "chatMute": if let place { let _ = engine.peers.togglePeerMuted(peerId: place.peerId, threadId: place.threadId).start() }
        case "chatTopics": if let peerId { header.topics == .chat ? open(PeerAndThreadId(peerId: peerId, threadId: nil)) : chats?.enter(.forum(peerId)) }
        case "placeBack": chats?.back()
        case "call": if let peerId { calls.place(peerId) }
        case "callHidden": calls.hide()
        default: return selection?.handle(name, arguments) == true || pages.handle(name)
        }
        return true
    }

    func seekNext(older: Bool) -> Bool { seek?.enter(older: older) ?? false }

    private func seekMessages() {
        guard let place, let history, !isScheduled else { return }
        if seek != nil { return app.focus(ClientChatSearch.field) }
        do {
            seek = try ClientChatSearch(app, account: account, engine: engine, menus: menus, pages: pages, place: place) { [weak history] in history?.reveal($0) }
        } catch {
            Log.warn("\(error)")
        }
    }

    private func find(_ text: String) {
        do {
            if search == nil {
                let made = try ClientSearch(app, account: account, labels: labels, avatars: avatars, sample: app.sample) { [weak self] peer, message in
                    self?.open(peer, message: message)
                    if message == nil { self?.leaveSearch() }
                }
                search = made
                app.place(made.tabs, "search-tabs")
                app.place(made.results, "search")
            }
            search?.find(text)
        } catch {
            Log.warn("\(error)")
        }
    }

    private func leaveSearch() {
        search = nil
        app.show(["searching": false, "search": ""])
    }

    private func submit(_ time: ClientSendTime = .now) {
        guard let history, let place, let shelf else { return }
        if history.isScheduled, time.time == nil, drafts[place]?.edit == nil {
            showDraft()
            return pickTime { [weak self] in self?.submit($0.silenced(time.isSilent)) }
        }
        let waits = header.isSlow && time.time == nil
        let findsDates = place.peerId.namespace == Namespaces.Peer.CloudUser, draft = drafts[place] ?? Draft(), formatted = draft.input.formatted(dates: findsDates)
        if let id = draft.edit?.id {
            guard !formatted.text.isEmpty, let message = history.message(id), let request = pendingEdits.begin(id) else { return showDraft() }
            let session = draft.editSession, input = draft.input
            let finish: (RequestEditMessageResult) -> Void = { [weak self] result in
                guard let self, let applied = self.pendingEdits.resolve(id, request, result) else { return }
                guard applied else { self.failed(); return }
                if self.drafts[place]?.finishEdit(session: session, input: input) == true {
                    if self.place == place { self.showDraft() }
                } else {
                    self.later[place]?.finishEdit(session: session, input: input)
                }
            }
            if formatted == Updated_ChatTextInputState(message).formatted(dates: findsDates) {
                finish(.done(true))
            } else {
                let _ = (engine.messages.requestEditMessage(messageId: id, text: formatted.text, media: .keep, entities: formatted.entities.isEmpty ? nil : TextEntitiesMessageAttribute(entities: formatted.entities), richText: nil, inlineStickers: [:])
                    |> deliverOnMainQueue).start(next: finish, error: { _ in finish(.done(false)) }, completed: { finish(.done(false)) })
            }
        } else {
            guard header.canAttach(offersStart: offersStart) || attachments.items(shelf).isEmpty else { return showDraft() }
            if let obstacle = obstacle(formatted.text, place, waits: waits) {
                showDraft()
                return app.ask(ClientDialog(text: obstacle, single: true)) { _ in }
            }
            guard let files = attachments.take(shelf) else { return showDraft() }
            if !files.isEmpty {
                history.send(Attachments.messages(files, caption: formatted.text, entities: formatted.entities, threadId: place.threadId, reply: draft.reply?.id), at: time)
            } else {
                let parts = formatted.text.isEmpty ? [] : ClientFormatting.split(formatted)
                if waits, parts.count + draft.forward.count > 1 {
                    showDraft()
                    return notice(parts.count > 1 ? "SlowMode.TooLong.Error" : "SlowMode.Multiple.Error")
                }
                history.send(parts, reply: draft.reply?.id, at: time)
            }
            if !draft.forward.isEmpty { history.forward(draft.forward, at: time) { [weak self] in self?.failed() } }
            if !isScheduled { draftStore.save(place, nil) }
            drafts[place] = nil
        }
        history.type(false)
        showDraft()
        if time.time != nil { showScheduled() }
    }

    private func remember(_ source: DownloadSource) {
        guard let message = source.message else { return }
        let item = RecentDownloadItem(messageId: message, resourceId: source.resource.id.stringRepresentation, timestamp: Int32(Date().timeIntervalSince1970), isSeen: true)
        let _ = addRecentDownloadItem(postbox: account.postbox, item: item).start()
    }

    private func saved(_ notice: FileSaver.Notice) {
        switch notice {
        case let .stored(file): app.ask(ClientDialog(title: file.lastPathComponent, text: file.displayPath, single: true)) { _ in }
        case .failed(is Downloads.Interrupted): app.ask(ClientDialog(text: labels.text("LocalAgent.EngineService.DownloadIncomplete"), single: true)) { _ in }
        case let .failed(error): app.ask(ClientDialog(text: labels.text("ReadingActions.SaveFailed", error.localizedDescription), single: true)) { _ in }
        }
    }

    func notice(_ key: String, _ arguments: String...) { app.ask(ClientDialog(text: arguments.isEmpty ? labels.text(key) : app.strings.formatted(key, arguments.map { .string($0) }) ?? labels.text(key), single: true)) { _ in } }

    func failed() { notice("UnknownError") }
}

extension ClientMain: ClientHistoryDelegate {
    func history(_ history: ClientHistory, header: ClientChatHeader) {
        guard self.history == nil || self.history === history else { return }
        self.header = header
        if !header.isEmpty { isStarted = false }
        if let topics = header.topics { showTabs(topics == .tabs) }
        showHeader()
    }

    private func showTabs(_ shown: Bool) {
        guard shown != (tabs != nil) else { return }
        tabs = nil
        if shown, let place, let topics = chats?.topics {
            do {
                tabs = try ClientTopicTabs(app, topics: topics, media: media, place: place) { [weak self] in self?.perform($0, in: place.peerId) }
            } catch {
                Log.warn("\(error)")
            }
        }
        app.place(tabs?.screen, "topics")
        app.show(["topics": .bool(tabs != nil)])
    }

    private func perform(_ action: ClientTopicTabs.Action, in peerId: PeerId) {
        switch action {
        case let .open(topic): open(PeerAndThreadId(peerId: peerId, threadId: topic))
        case let .menu(topic): rowMenu(PeerAndThreadId(peerId: peerId, threadId: topic))
        case .list:
            leaveSearch()
            pages.leaveSettings()
            pages.leaveContacts()
            chats?.toggle(peerId)
        case let .pin(topics):
            let _ = (engine.peers.setForumChannelPinnedTopics(id: peerId, threadIds: topics) |> deliverOnMainQueue).start(error: { [weak self] _ in self?.failed() })
        }
    }

    func history(_ history: ClientHistory, enter topic: Int64) { open(PeerAndThreadId(peerId: history.peerId, threadId: topic)) }

    private func showHeader() {
        guard let place else { return }
        app.show(["chat": ["title": .string(header.title), "status": .string(header.status), "connection": .string(header.connection), "typing": .string(header.typing), "writable": .bool(header.writable), "attachable": .bool(header.attachable), "muted": .bool(header.muted),
                           "closed": .bool(header.isClosed), "scheduled": .bool(header.isScheduled), "hasScheduled": .bool(header.hasScheduled || !isScheduled && keepsPlans(place)), "start": .bool(offersStart), "callable": .bool(header.isCallable), "forum": .string(place.threadId == nil || tabs != nil ? "" : String(place.peerId.toInt64()))]])
    }

    func history(_ history: ClientHistory, newest unread: Int?) {
        guard self.history === history else { return }
        app.show(["newest": unread.map { .int($0) } ?? .null])
    }

    func history(_ history: ClientHistory, open peerId: PeerId) { open(peerId) }

    func history(_ history: ClientHistory, show id: MessageId) { reveal(id, from: history.isScheduled && id.peerId == history.peerId ? history.place : nil) }

    func history(_ history: ClientHistory, command text: String) { if !history.isScheduled { history.send(text, reply: nil) } }

    func historyRemoved(_ history: ClientHistory) {
        drafts[history.place] = nil
        later[history.place] = nil
        attachments.clear(history.place)
        attachments.clear(Self.shelf(planned: history.place))
        guard self.history === history else { return }
        [.tabs, .chat].contains(header.topics) ? open(PeerAndThreadId(peerId: history.peerId, threadId: nil)) : close()
    }

    func history(_ history: ClientHistory, visit link: String) {
        if link.hasPrefix(ClientLink.masked) {
            let target = String(link.dropFirst(ClientLink.masked.count))
            guard case .web = ClientRoute(target) else { return app.visit(target) }
            app.ask(ClientDialog(title: labels.text("Chat.Message.OpenLink"), text: target, ok: labels.text("Chat.Message.OpenLink"))) { [weak self] in if $0 == "ok" { self?.app.visit(target) } }
        } else if link.hasPrefix(ClientLink.peer) {
            if let id = Int64(link.dropFirst(ClientLink.peer.count)) { open(PeerId(id)) }
        } else if link.hasPrefix(ClientLink.person) {
            if let id = Int64(link.dropFirst(ClientLink.person.count)) { pages.profile(PeerId(id)) }
        } else if link.hasPrefix(ClientLink.name) {
            follow(.name(String(link.dropFirst(ClientLink.name.count))), message: nil)
        } else if !link.hasPrefix(ClientLink.search) {
            app.visit(link)
        }
    }

    func history(_ history: ClientHistory, toggle item: ClientTodo.Item, in id: MessageId) {
        guard history === self.history, id.peerId == history.peerId, pendingTasks.begin(id, item: item.task.id) else { return }
        let finish = { [weak self] (failed: Bool) in
            guard let self, self.pendingTasks.finish(id, item: item.task.id, failed: failed) else { return }
            let reloaded: () -> Void = { [weak self] in self?.pendingTasks.reloaded(id) }
            let refresh = self.engine.messages.getMessagesLoadIfNecessary([id], strategy: .cloud(skipLocal: true))
            let _ = (refresh |> deliverOnMainQueue).start(error: { _ in reloaded() }, completed: reloaded)
        }
        let current = engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id), TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
        let _ = (current |> deliverOnMainQueue).start(next: { [weak self, weak history] message, peer in
            guard let self, let history, history === self.history, let message = message?._asMessage() else { return finish(false) }
            switch ClientTodo.change(item, in: message, account: self.account.peerId, premium: peer?.isPremium == true) {
            case .stale: break
            case .forwarded: self.notice("Chat.Message.Todo.EditForwardedError")
            case .restricted: self.notice("Chat.Message.Todo.EditRestrictedError", self.labels.person(message.author))
            case .premium: self.notice("Chat.Message.Todo.CompletePremium")
            case let .update(completed, incompleted):
                let update = self.engine.messages.requestUpdateTodoMessageItems(messageId: id, completedIds: completed, incompletedIds: incompleted)
                let _ = (update |> deliverOnMainQueue).start(error: { [weak self, weak history] _ in
                    finish(true)
                    if let self, let history, history === self.history { self.failed() }
                }, completed: { finish(false) })
                return
            }
            finish(false)
        })
    }

    func historyCalls(_ history: ClientHistory, _ message: Message?) {
        if case .conferenceCall? = (message?.media.first as? TelegramMediaAction)?.action, let message { calls.join(message.id) } else { calls.place(history.place.peerId) }
    }

    func history(_ history: ClientHistory, press file: ClientItem) {
        if file.isUploading, let message = file.message.flatMap(history.message) {
            delete([message], .forLocalPeer)
        } else if let source = media.source(file) {
            saver.press(source)
        }
    }

    func history(_ history: ClientHistory, menu message: Message, asGroup: Bool) {
        let photos = history.albumPhotos(containing: message.id)
        let forward = history.forwardTargets(message.id, asGroup: asGroup)
        let facts = messageFacts(message, message.peers[message.id.peerId], groupPhotos: photos.count, canForward: !forward.isEmpty)
        let supported = Set(["reply", "copyLayout", "copyLink", "edit", "pin", "forward", "delete", "copyMedia", "saveFile", "saveImage", "saveAllPhotos", "unvote", "stopPoll", "sendNow", "reschedule"] + (isScheduled ? [] : ["select"]))
        app.choose(menus.items("chat.message.menu", facts, supported: supported), reactions: offered(message).map { reaction in
            ["key": .string(ClientReactions.id(reaction)), "emoji": .string(ClientReactions.glyph(reaction)), "alt": "", "stars": false, "selected": .bool(message.effectiveReactions(isTags: message.areReactionsTags(accountPeerId: account.peerId))?.contains { $0.value == reaction && $0.isSelected } == true)]
        }) { [weak self, weak history] in
            guard let self else { return }
            if ClientMenus.name($0) == "react" {
                if let history, let reaction = $0.asList?.last?.asString.flatMap(ClientReactions.reaction) { self.history(history, react: reaction, to: message) }
                return
            }
            let action = ClientMenus.name($0)
            if action == "forward" {
                guard let history, self.history === history, !forward.isEmpty, history.forwardTargets(message.id, asGroup: asGroup) == forward else { return }
                let preview = forward.count > 1 ? self.labels.album(photos: photos.count, videos: forward.count - photos.count) : self.labels.preview(message)
                self.carry(forward, preview: preview)
                return
            }
            if action == "select" { return self.select(message.id, asGroup: asGroup, in: history) }
            guard action == "saveAllPhotos" else { return self.perform(action, message) }
            let sources = photos.compactMap(self.media.source)
            guard sources.count == photos.count else { return }
            self.saver.savePhotos(sources) { [weak self, weak history] in
                guard let history, self?.history === history else { return false }
                return history.albumPhotos(containing: message.id).elementsEqual(photos) {
                    $0.message == $1.message && $0.key == $1.key && $0.original?.resource.id == $1.original?.resource.id
                }
            }
        }
    }

    private func offered(_ message: Message) -> [ClientReactions.Reaction] {
        guard message.id.namespace == Namespaces.Message.Cloud, labels.service(message) == nil, message.id.peerId.namespace != Namespaces.Peer.SecretChat,
              !message.areReactionsTags(accountPeerId: account.peerId) else { return [] }
        return ClientReactions.offered(available, settings: history?.reactions, present: message.effectiveReactions(isTags: false) ?? [], isPremium: isPremium)
    }

    var reactionLimit: Int { Int(limits.maxReactionsPerMessage) }

    private func messageFacts(_ message: Message, _ peer: Peer?, groupPhotos: Int, canForward: Bool) -> [String: Value] {
        let own = message.author?.id == account.peerId, cloud = message.id.namespace == Namespaces.Message.Cloud
        let service = labels.service(message) != nil, channel = peer as? TelegramChannel, post: Bool = { if case .broadcast? = channel?.info { return true } else { return false } }()
        let guarded = media.isProtected(message), item = media.item(message)
        let poll = message.media.lazy.compactMap { $0 as? TelegramMediaPoll }.first.map { ChatPollRules($0) }
        let planned = message.id.namespace == Namespaces.Message.ScheduledCloud, mode = isScheduled ? "scheduled" : "history"
        let editable = !service && poll == nil && message.forwardInfo == nil && !message.text.isEmpty && (planned || cloud && (own || (post && channel?.hasPermission(.editAllMessages) == true))
            && (post || peer?.id == account.peerId || Int32(Date().timeIntervalSince1970) - message.timestamp < 172_800))
        return [
            "isPoll": .bool(poll != nil), "poll": poll.map { ["closed": .bool($0.poll.isClosed), "quiz": .bool($0.isQuiz), "voted": .bool($0.isVoted), "revotingDisabled": .bool($0.poll.revotingDisabled), "canStop": .bool(own && message.forwardInfo == nil), "canViewStats": false, "canDeleteOption": false] } ?? .null,
            "canReply": .bool(cloud && !service && !header.isClosed && (place?.threadId != nil || !message.isInLockedTopic) && peer.map { canSendMessagesToPeer(EnginePeer($0)) } == true), "action": .bool(service), "incoming": .bool(!own),
            "linkKind": cloud && channel != nil ? "channel" : .null, "protected": .bool(guarded), "textLayout": .bool(!message.text.isEmpty), "textCopyAllowed": true, "knownPlainPeer": true,
            "canEdit": .bool(editable), "peerAlive": true, "sameChat": true, "mode": .string(mode), "chatMode": .string(mode), "pinned": .bool(message.tags.contains(.pinned)),
            "pinRule": .string(!pinnable(message) ? "" : channel != nil ? "channel" : peer is TelegramGroup ? "group" : peer?.id == account.peerId ? "self" : "user"),
            "forward": canForward ? ["submenu": false] : .null, "canDelete": .bool(ClientDeletion.allows([message], account: account.peerId)), "translations": [:], "untranslated": [], "emojiPacks": 0, "groupPhotos": .int(groupPhotos), "views": 0,
            "media": item.map { $0.isGuarded || $0.kind == .sticker } ?? true ? .null : ["kind": item?.kind == .photo ? "image" : "file", "complete": .bool(item.flatMap(media.photo) != nil)],
            "failed": .bool(message.flags.contains(.Failed)), "unsent": .bool(message.flags.contains(.Unsent)), "sending": .bool(message.flags.contains(.Sending)),
            "scheduled": .bool(isScheduled), "scheduledCloud": .bool(planned), "hasPeer": .bool(peer != nil),
        ]
    }

    private func pinnable(_ message: Message) -> Bool { header.pinnable && !header.isClosed && message.id.peerId == peerId && message.id.namespace == Namespaces.Message.Cloud }

    func delete(_ messages: [Message], _ type: InteractiveMessagesDeletionType) {
        let _ = engine.messages.deleteMessagesInteractively(messageIds: messages.map(\.id), type: type).start(completed: { [attachments] in messages.forEach { attachments.forget($0.media) } })
    }

    private func perform(_ action: String, _ message: Message) {
        let id = message.id
        switch action {
        case "reply":
            draft {
                $0.edit = nil
                $0.reply = (id, labels.person(message.author), labels.preview(message))
            }
            persistDraft()
            app.focus("draft")
        case "copyLayout": _ = Screen.copy(message.text)
        case "copyMedia":
            if let photo = media.item(message).flatMap(media.photo) { ClientPictures.copy(photo) { [weak self] in if !$0 { self?.failed() } } }
        case "copyLink":
            exporting.set((engine.messages.exportMessageLink(peerId: id.peerId, messageId: id) |> deliverOnMainQueue).start(next: { [weak self] link in
                guard let self else { return }
                if let link { _ = Screen.copy(link) } else { self.failed() }
            }))
        case "edit":
            if let place { draftStore.flush(place: place) }
            draft { $0.edit = (id, labels.preview(message), Updated_ChatTextInputState(message)) }
            app.focus("draft")
        case "pin":
            guard pinnable(message) else { return }
            let update: PinnedMessageUpdate = message.tags.contains(.pinned) ? .clear(id: id) : .pin(id: id, silent: true, forThisPeerOnlyIfPossible: false)
            let _ = (engine.messages.requestUpdatePinnedMessage(peerId: id.peerId, update: update) |> deliverOnMainQueue).start(error: { [weak self] _ in self?.failed() })
        case "sendNow": let _ = (pages.account.schedule.sendNow(id) |> deliverOnMainQueue).start(error: { [weak self] _ in self?.failed() })
        case "reschedule":
            pages.schedule(id.peerId, isSeen: header.isSeen, at: message.timestamp, period: message.scheduleRepeatPeriod) { [weak self] in
                guard let self, let time = $0.time else { return }
                let _ = (self.pages.account.schedule.move(id, to: time, period: $0.period) |> deliverOnMainQueue).start(error: { [weak self] _ in self?.failed() })
            }
        case "saveFile", "saveImage": if let source = media.item(message).flatMap(media.source) { saver.saveAs(source) }
        case "unvote":
            vote([], message) { [weak self] _ in self?.failed() }
        case "stopPoll":
            let kind = message.media.contains { ($0 as? TelegramMediaPoll).map { ChatPollRules($0).isQuiz } == true } ? "Quiz" : "Poll"
            app.ask(ClientDialog(title: labels.text("Chat.\(kind).Stop.Confirm.Header"), text: labels.text("Chat.\(kind).Stop.Confirm.Text"), ok: labels.text("Chat.\(kind).Stop"), destructive: true)) { [weak self] in
                guard let self, $0 == "ok" else { return }
                let _ = (self.app.sample ? ClientSample.close(self.account.postbox, id) : self.engine.messages.requestClosePoll(messageId: id)).start()
            }
        case "delete": delete([id])
        default: break
        }
    }
}

extension ClientMain {
    private struct ChatFacts {
        let peer: Peer?
        let muted: Bool
        let pinned: Bool
        let unread: Bool
        let forum: Bool
        let archived: Bool
        let timer: Int32?
    }

    private func chat(_ id: PeerId, _ done: @escaping (ChatFacts) -> Void) {
        let read: Signal<ChatFacts, NoError> = account.postbox.transaction { transaction -> ChatFacts in
            let peer = transaction.getPeer(id), state = transaction.getCombinedPeerReadState(id), inclusion = transaction.getPeerChatListInclusion(id)
            let settings = transaction.getPeerNotificationSettings(id: id) as? TelegramPeerNotificationSettings
            var pinned = false, archived = false
            if case let .ifHasMessagesOrOneOf(group, index, _) = inclusion { (pinned, archived) = (index != nil, group != .root) }
            let cached = transaction.getPeerCachedData(peerId: id)
            let timeout = (cached as? CachedUserData)?.autoremoveTimeout ?? (cached as? CachedGroupData)?.autoremoveTimeout ?? (cached as? CachedChannelData)?.autoremoveTimeout
            var timer: Int32?
            if case let .known(value)? = timeout { timer = value?.effectiveValue ?? 0 }
            let isForum = ClientTopics.isListed(peer, cached)
            let unread = isForum ? transaction.getMessageHistoryThreadIndex(peerId: id, limit: 20).contains { $0.info.summary.totalUnreadCount > 0 } : state?.isUnread == true
            return ChatFacts(peer: peer, muted: settings?.isMuted ?? false, pinned: pinned, unread: unread, forum: isForum, archived: archived, timer: timer)
        }
        facts.set((read |> deliverOnMainQueue).start(next: done))
    }

    private func rowMenu(_ place: PeerAndThreadId) {
        let id = place.peerId
        guard place.threadId == nil else {
            chats?.topics.menu(place) { [weak self] in self?.chats?.menu($0, $1, $2) }
            return
        }
        chat(id) { [weak self] chat in
            guard let self else { return }
            let own = id == self.account.peerId, kind = self.labels.kind(chat.peer), kinds = ["supergroup": "megagroup", "channel": "broadcast"]
            let facts: [String: Value] = [
                "kind": "chat", "root": true, "peer": true, "resolved": true, "resolvedSelf": .bool(own), "saved": false, "peerId": .string(String(id.toInt64())), "pinned": .bool(self.chats?.folder?.data?.includePeers.pinnedPeers.contains(id) ?? chat.pinned), "muted": .bool(chat.muted),
                "unread": .bool(chat.unread), "markAsUnread": .bool(!chat.unread && !chat.forum), "secret": .bool(id.namespace == Namespaces.Peer.SecretChat), "user": .bool(kind == "user"), "peerKind": .string(kinds[kind] ?? kind),
                "canArchive": .bool(!own), "associatedRoot": true, "archived": .bool(chat.archived), "folders": [], "cloudSounds": [], "sound": "default", "publicName": .bool(chat.peer?.addressName != nil),
            ]
            let supported: Set<String> = ["pin", "mute", "muteFor", "read", "unread", "archive", "clearHistory", "delete"]
            self.chats?.menu(facts, supported) { [weak self] in self?.perform($0, id, chat) }
        }
    }

    private func owned(_ peer: Peer?) -> Bool {
        if case .creator? = (peer as? TelegramGroup)?.role { return true }
        return false
    }

    private func chatMenu() {
        guard let place, let peerId else { return }
        guard place.threadId == nil else { return rowMenu(place) }
        chat(peerId) { [weak self] chat in
            guard let self else { return }
            let own = peerId == self.account.peerId, kind = self.labels.kind(chat.peer), user = chat.peer as? TelegramUser
            var peer: [String: Value] = ["user": .bool(user != nil), "me": .bool(own), "bot": .bool(user?.botInfo != nil), "servicePeer": .bool(chat.peer.map(isServicePeer) == true), "clearHistory": .bool(kind != "channel"), "kind": .string(kind)]
            if let timer = chat.timer, kind == "user" || (chat.peer as? TelegramChannel)?.hasPermission(.deleteAllMessages) == true || owned(chat.peer) {
                peer["timer"] = ["selected": .int(Int(timer)), "values": .list([0, 86400, 604_800, 2_678_400].map { ["value": .int($0), "label": .string(self.labels.span(Int32($0)))] })]
            }
            let facts: [String: Value] = ["mode": "history", "locationPeer": true, "muted": own ? .null : .bool(chat.muted), "peer": .record(LoomRecord(peer))]
            self.app.choose(self.menus.items("chat.actions.menu", facts, supported: ["edit", "notifications", "timer", "createGroup", "clearHistory", "leave"])) { [weak self] in self?.perform($0, peerId, chat) }
        }
    }

    private func perform(_ pick: Value, _ id: PeerId, _ chat: ChatFacts) {
        let amount = Int32(clamping: pick.asList?.dropFirst().first?.asInt ?? 0)
        switch ClientMenus.name(pick) {
        case "edit": if peerId == id { select([]) }
        case "pin":
            let _ = (engine.peers.toggleItemPinned(location: (chats?.folder?.id).map { .filter($0) } ?? .group(chat.archived ? Namespaces.PeerGroup.archive : .root), itemId: .peer(id)) |> deliverOnMainQueue).start(next: { [weak self] result in
                if case let .limitExceeded(_, limit) = result, let self { self.app.ask(ClientDialog(text: self.labels.text("Premium.Limit.Pin.Info", String(limit), String(limit * 2)).replacingOccurrences(of: "**", with: ""), single: true)) { _ in } }
            })
        case "mute", "notifications": let _ = engine.peers.togglePeerMuted(peerId: id, threadId: nil).start()
        case "muteFor": let _ = engine.peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: amount).start()
        case "read", "unread": let _ = engine.messages.togglePeersUnreadMarkInteractively(peerIds: [id], setToValue: ClientMenus.name(pick) == "unread").start()
        case "archive": let _ = engine.peers.updatePeersGroupIdInteractively(peerIds: [id], groupId: chat.archived ? .root : .archive).start()
        case "createGroup": pages.createGroup(with: [id])
        case "timer":
            let _ = (engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: id, timeout: amount == 0 ? nil : amount) |> deliverOnMainQueue).start(error: { [weak self] _ in self?.failed() })
        case "clearHistory":
            app.ask(ClientDialog(title: labels.text("Chat.Context.ClearHistory"), text: labels.title(chat.peer), ok: labels.text("Chat.Context.ClearHistory"), destructive: true)) { [weak self] in
                if $0 == "ok" { let _ = self?.engine.messages.clearHistoryInteractively(peerId: id, threadId: nil, type: .forLocalPeer).start() }
            }
        case "delete", "leave":
            let keys = ["user": "ChatList.Context.DeleteChat", "group": "ChatList.Context.DeleteAndExit", "supergroup": "ChatList.Context.LeaveGroup", "channel": "ChatList.Context.LeaveChannel"]
            let title = labels.text(keys[labels.kind(chat.peer)] ?? "ChatList.Context.DeleteChat")
            app.ask(ClientDialog(title: title, text: labels.title(chat.peer), ok: title, destructive: true)) { [weak self] in
                guard let self, $0 == "ok" else { return }
                let _ = self.engine.peers.removePeerChat(peerId: id, reportChatSpam: false).start()
                self.attachments.clear(id)
                self.pages.clear()
                self.chats?.leave(id)
                if self.peerId == id { self.close() }
            }
        default: break
        }
    }

    private func close() {
        endSelection()
        leaveScheduled()
        history?.type(false)
        history = nil
        seek = nil
        keyboard = nil
        showTabs(false)
        chats?.select(nil)
        pages.location.set(.single([:]))
        app.show(["chat": .null, "keyboard": .null])
    }
}
