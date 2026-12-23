import ClientDownloads
import ClientSession
import ClientUploads
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientMain {
    struct Draft {
        private var composed = Updated_ChatTextInputState()
        var reply: (id: MessageId, author: String, preview: String)?
        var forward: [MessageId] = []
        var edit: (id: MessageId, preview: String, input: Updated_ChatTextInputState)?

        var input: Updated_ChatTextInputState {
            get { edit?.input ?? composed }
            set {
                if edit != nil { edit?.input = newValue } else { composed = newValue }
            }
        }

        mutating func write(_ text: String) {
            let whole = composed.string.isEmpty ? text : composed.string + "\n" + text, end = whole.utf16.count
            composed = Updated_ChatTextInputState(string: whole, attributes: composed.attributes, selectionRange: end ..< end)
        }

        var forwarding: Bool { edit == nil && !forward.isEmpty }

        mutating func closeQuote() {
            if edit != nil { edit = nil } else { reply = nil; forward = [] }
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
    private(set) var chats: ClientChats?
    private var search: ClientSearch?
    private(set) var history: ClientHistory?
    private var header = ClientChatHeader()
    private var drafts: [PeerAndThreadId: Draft] = [:]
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
    private let savedVisibility = MetaDisposable()
    private var savedPeers: ClientSavedPeers?
    private let facts = MetaDisposable()
    private let limiting = MetaDisposable()
    private let countries = MetaDisposable()
    private let draftWatch = MetaDisposable()
    private let draftReplyLookup = MetaDisposable()
    private lazy var draftStore = ClientDraftStore(engine: engine)
    private(set) lazy var composer = ClientComposer(write: { [weak self] in self?.app.window?.write($0, to: ClientComposer.field) }, changed: { [weak self] in self?.keepDraft() })
    let answering = MetaDisposable()
    private let offering = MetaDisposable()
    private var available: AvailableReactions?
    private var isPremium = false
    var keyboard: ClientReplyKeyboard?
    private lazy var saver = FileSaver(media.downloads) { [weak self] in self?.saved($0) }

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
        pages = ClientPages(app, account: ClientAccount(account, accounts: app.session.accounts, labels: labels, avatars: avatars, sample: app.sample, proxy: app.proxies?.summary ?? .single(.null), manager: app.session.manager), labels: labels, avatars: avatars)
        pages.account.registerSticker = { [media] in media.sticker($0) }
        pages.emoji = { [media] in media.draw($0, $1, $2, on: $3) || media.custom($0, $1, $2, on: $3) }
        pages.chat = { [weak self] in self?.open($0) }
        pages.reveal = { [weak self] in self?.reveal($0) }
        pages.folder = { [weak self] id in
            self?.leaveSearch()
            self?.pages.leaveSettings()
            self?.chats?.enter(.folder(id))
        }
        pages.leave = { [weak self] id in self?.chat(id) { self?.perform("leave", id, $0) } }
        let chats = try ClientChats(app, account: account, media: media, avatars: avatars, open: { [weak self] in $1 ? self?.open($0.peerId) : self?.open($0) }, menu: { [weak self] in self?.rowMenu($0) }, folderMenu: { [weak self] in self?.pages.account.folders.menu($0) })
        self.chats = chats
        attachments.changed = { [weak self] in if $0 == self?.place { self?.showFiles() } }
        attachments.refused = { [weak self] in self?.refused($0, $1) }
        let data = engine.data
        limiting.set((data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
            |> mapToSignal { data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: $0?.isPremium == true)) }
            |> deliverOnMainQueue).start(next: { [weak self] limits in
                self?.limits = limits
                self?.isPremium = limits.maxReactionsPerMessage > EngineConfiguration.UserLimits.defaultValue.maxReactionsPerMessage
                self?.attachments.maximumBytes = Int64(limits.maxUploadFileParts) << 19
            }))
        countries.set((engine.localization.getCountriesList(accountManager: app.session.manager, langCode: ClientLanguage.system.code)
            |> deliverOnMainQueue).start(next: { if !$0.isEmpty { ClientPhone.countries = $0 } }))
        app.art = { [weak self] in self?.thumbnail($0, $1, $2) ?? false }
        app.window?.editors[ClientComposer.field] = composer
        offering.set((engine.stickers.availableReactions() |> deliverOnMainQueue).start(next: { [weak self] in self?.available = $0 }))
        app.place(chats.screen, "chats")
        app.show(["stage": "main"])
        if app.sample { ClientSample.arrange(engine) }
    }

    deinit {
        shutdown()
    }

    func shutdown() {
        draftStore.flush()
        draftWatch.dispose()
        draftReplyLookup.dispose()
        history?.type(false)
        media.stop()
        resolving.dispose()
        exporting.dispose()
        routing.dispose()
        savedVisibility.dispose()
        savedPeers = nil
        facts.dispose()
        limiting.dispose()
        countries.dispose()
        answering.dispose()
        offering.dispose()
    }

    private var place: PeerAndThreadId? { history?.place }
    private var peerId: PeerId? { place?.peerId }
    private var savedRoot: PeerAndThreadId { PeerAndThreadId(peerId: account.peerId, threadId: nil) }

    func persistDraft() {
        guard let place, history?.savedSource == nil else { return }
        let current = drafts[place] ?? Draft()
        let formatted = current.input.formatted
        draftStore.schedule(place: place, text: formatted.text, entities: formatted.entities, reply: current.reply?.id, isEditing: current.edit != nil)
    }

    private func adoptReply(_ replyId: MessageId, for place: PeerAndThreadId) {
        if let message = history?.message(replyId) {
            drafts[place, default: Draft()].reply = (replyId, labels.person(message.author), labels.preview(message))
            return
        }
        drafts[place, default: Draft()].reply = (replyId, labels.person(nil), "")
        let lookup: Signal<Message?, NoError> = account.postbox.transaction { $0.getMessage(replyId) }
        draftReplyLookup.set((lookup |> deliverOnMainQueue).start(next: { [weak self] message in
            guard let self, let message, self.place == place, self.drafts[place]?.reply?.id == replyId else { return }
            self.drafts[place]?.reply = (replyId, self.labels.person(message.author), self.labels.preview(message))
            self.showDraft()
        }))
    }

    private func observeDraft(_ stored: ClientStoredDraft?, for place: PeerAndThreadId) {
        guard self.place == place else { return }
        draftStore.noteObserved(place, stored)
        let local = drafts[place] ?? Draft()
        if ClientDraftSync.shouldAdoptExternal(stored, localText: local.input.string, isEditing: local.edit != nil), let stored {
            let attributes = stored.entities.isEmpty ? [] : chatTextAttributes(from: TextEntitiesMessageAttribute(entities: stored.entities))
            drafts[place, default: Draft()].input = Updated_ChatTextInputState(string: stored.text, attributes: attributes)
            if drafts[place]?.reply == nil, let replyId = stored.reply { adoptReply(replyId, for: place) }
        } else if arriving.isEmpty {
            return
        }
        if !arriving.isEmpty {
            arriving.forEach { drafts[place, default: Draft()].write($0) }
            arriving = []
            persistDraft()
        }
        showDraft()
    }

    private func watchDraft(for place: PeerAndThreadId) {
        draftReplyLookup.set(nil)
        if place.threadId == nil {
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

    func follow(_ target: ClientRoute.Target, message: Int32?, action: ClientRoute.Action? = nil) {
        let found: Signal<EnginePeer?, NoError>, missing: String
        switch target {
        case let .peer(id): (found, missing) = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)), "Alert.PrivateChannel.AccessError")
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
            guard let message else { return self?.open(peer.id, action: action) ?? () }
            self?.reveal(MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: message), action: action)
        }))
    }

    func share(_ text: String, replaces: Bool = false) {
        leaveSearch()
        pages.leaveSettings()
        carry([], text: text, replaces: replaces)
    }

    private func carry(_ messages: [MessageId], preview: String = "", text: String? = nil, replaces: Bool = false) {
        (forwarding, sharing) = (messages, text.map { ($0, replaces) })
        app.show(["forwarding": .string(Self.line(preview)), "sharing": .string(Self.line(text ?? ""))])
    }

    private static func line(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: " ") }

    private var offersStart: Bool {
        guard let place, header.isBot, header.writable, place.threadId == nil else { return false }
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
        let link: Signal<ExternalJoiningChatState, JoinLinkInfoError> = app.sample ? .single(ClientSampleChannels.invited(hash)) : engine.peers.joinLinkInformation(hash)
        resolving.set((link |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            switch state {
            case let .alreadyJoined(peer), let .peek(peer, _): open(peer.id)
            case .invalidHash: notice("Link.Expired")
            case let .invite(invite) where invite.subscriptionPricing != nil: app.refuse()
            case let .invite(invite): app.ask(ClientInvite(invite).dialog(app.strings)) { [weak self] in if $0 == "ok" { self?.accept(hash) } }
            }
        }, error: { [weak self] in self?.notice($0 == .flood ? "JoinLink.FloodError" : "UnknownError") }))
    }

    private func accept(_ hash: String) {
        resolving.set((engine.peers.joinChatInteractively(with: hash) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard case let .joined(peer?) = result else { return self?.app.refuse() ?? () }
            self?.open(peer.id)
        }, error: { [weak self] in self?.notice(Self.refusals[$0] ?? "UnknownError") }))
    }

    private static let refusals: [JoinLinkError: String] = [.requestSent: "RequestJoin.Sent", .tooMuchJoined: "Join.ChannelsTooMuch", .flood: "JoinLink.FloodError"]

    func draft(_ change: (inout Draft) -> Void) {
        guard let place, history?.savedSource == nil else { return }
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

    private func reveal(_ id: MessageId, action: ClientRoute.Action? = nil) {
        routing.set((account.postbox.transaction { $0.getMessage(id) } |> deliverOnMainQueue).start(next: { [weak self] message in
            guard let message else { self?.open(PeerAndThreadId(peerId: id.peerId, threadId: nil), message: id, action: action); return }
            self?.open(id.peerId, message: message, action: action)
        }))
    }

    func open(_ place: PeerAndThreadId, message: MessageId? = nil, action: ClientRoute.Action? = nil) {
        guard place.savedSource(own: account.peerId) == nil else { return }
        routing.set(nil)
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
        if sharing != nil || !forwarding.isEmpty { carry([]) }
        parameter = nil
        switch action {
        case let .write(text): added.append(text)
        case let .start(value): parameter = value
        case nil: break
        }
        if isShown, arriving.isEmpty {
            added.forEach { drafts[place, default: Draft()].write($0) }
        } else {
            arriving = isShown ? arriving + added : added
        }
        guard showHistory(place, message: message) else { return }
        if replacement != nil || isShown && !added.isEmpty { persistDraft() }
    }

    private func showHistory(_ place: PeerAndThreadId, message: MessageId? = nil) -> Bool {
        pages.clear()
        if self.place != place {
            if let previous = history, previous.savedSource == nil { draftStore.flush(place: previous.place) }
            isStarted = false
            history?.type(false)
            media.stop()
            do {
                header = ClientChatHeader()
                keyboard = nil
                app.show(["keyboard": .null])
                let made = try ClientHistory(app, account: account, place: place, media: media, avatars: avatars, delegate: self)
                history = made
                savedVisibility.set(nil)
                if place.peerId != account.peerId {
                    dismissSavedChats()
                } else if made.savedSource == nil, app.screens["saved-sidebar"] == nil {
                    savedPeers = nil
                }
                app.place(made.screen, "history")
                app.show(["newest": .null, "saved": .bool(place == savedRoot), "savedThread": .bool(made.savedSource != nil)])
                chats?.select(place)
                if made.savedSource == nil {
                    watchDraft(for: place)
                } else {
                    draftWatch.set(nil)
                    draftReplyLookup.set(nil)
                }
                pages.location.set(.single(["peer": .string(String(place.peerId.toInt64())), "thread": .bool(place.threadId != nil)]))
                showFiles()
            } catch {
                Log.warn("\(error)")
                return false
            }
        }
        showDraft()
        showHeader()
        if let message { history?.reveal(message) }
        if history?.savedSource == nil { app.focus("draft") }
        return true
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
        composer.show(draft.input)
        app.show(["draft": .string(draft.input.string), "quote": accessory])
    }

    private func keepDraft() {
        if let place, history?.savedSource == nil {
            drafts[place, default: Draft()].input = composer.input
            persistDraft()
        }
    }

    private func showFiles() {
        let files = place.map(attachments.items) ?? [], ids = files.map(\.id)
        if let last = ids.last, !staged.contains(last) { app.show(["attachedLast": .string(String(last))]) } else if ids.count < staged.count { app.show(["attachedLast": ""]) }
        staged = ids
        app.show(["attached": .list(files.map { item in
            ["id": .string(String(item.id)), "name": .string(item.name), "info": .string(item.ready.map { labels.bytes($0.bytes) } ?? ""), "ready": .bool(item.ready != nil), "photo": .bool(item.ready?.photo != nil)]
        })])
    }

    private func thumbnail(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard name.hasPrefix(Self.thumbnail), let place, let made = attachments.items(place).first(where: { String($0.id) == name.dropFirst(Self.thumbnail.count) })?.ready, let size = made.photo else { return false }
        let scale = max(rect.width / CGFloat(size.width), rect.height / CGFloat(size.height)), whole = CGSize(width: CGFloat(size.width) * scale, height: CGFloat(size.height) * scale)
        let picture = CGRect(x: rect.midX - whole.width / 2, y: rect.midY - whole.height / 2, width: whole.width, height: whole.height)
        media.picture(attachments.file(made))?.draw(canvas, rect, picture: picture)
        return true
    }

    private static let thumbnail = "client-attached:"

    private func attach(_ files: [URL]? = nil) {
        guard let place, history?.savedSource == nil, header.writable, header.attachable, !header.isClosed, !offersStart else { return }
        guard drafts[place]?.edit == nil else { return notice("Chat.Edit.Attach.Error") }
        if let files { return attachments.add(files, to: place, asPhotos: true) }
        let choices: [Value] = [["title": .string(labels.text("InputAttach.Popover.Photo")), "icon": "menu_shared_media", "id": "photo"], ["title": .string(labels.text("InputAttach.Popover.File")), "icon": "menu_file", "id": "file"]]
        app.choose(choices) { [weak self] in self?.attachments.choose(for: place, asPhotos: $0.asString == "photo") }
    }

    private func refused(_ reason: Attachments.Refusal, _ place: PeerAndThreadId) {
        switch reason {
        case .noPicker: notice("Chat.DropTitle")
        case let .unreadable(name): notice("AIAssistant.ChatContents.CouldNotReadFile", name)
        case let .notAPhoto(file):
            app.ask(ClientDialog(title: file.lastPathComponent, text: labels.text("PreviewSender.SendAsFile"), ok: labels.text("PreviewSender.Dialog.File"))) { [weak self] in
                if $0 == "ok" { self?.attachments.add([file], to: place, asPhotos: false) }
            }
        case let .tooLarge(limit): notice("App.MaxFileSizeNew", labels.bytes(limit))
        case let .failed(error): notice("ReadingActions.SaveFailed", error)
        }
    }

    private func obstacle(_ caption: String, _ place: PeerAndThreadId) -> String? {
        let files = attachments.items(place).compactMap(\.ready)
        if files.isEmpty { return nil }
        if header.isSlow, Attachments.exceedsSlowMode(files, forwards: drafts[place]?.forward.count ?? 0) { return labels.text("SlowMode.Multiple.Error") }
        if caption.utf16.count > Int(limits.maxCaptionLength) { return labels.text("Premium.Limit.Locked.Caption.Info", String(limits.maxCaptionLength)).replacingOccurrences(of: "**", with: "") }
        if header.photosBanned, files.contains(where: { $0.photo != nil }) { return labels.text("Channel.Persmission.Denied.SendPhoto.DefaultRestrictedText") }
        if header.filesBanned, files.contains(where: { $0.photo == nil }) { return labels.text("Channel.Persmission.Denied.SendFile.DefaultRestrictedText") }
        return nil
    }

    func handle(_ name: String, _ arguments: [Value]) -> Bool {
        let value = arguments.first?.asString ?? ""
        switch name {
        case "toggleForum" where value == "saved|": toggleSavedChats()
        case "savedDismiss": dismissSavedChats()
        case "savedEscape":
            if let sidebar = app.screens["saved-sidebar"], sidebar.value("searching").isTruthy || sidebar.value("searchOpen").isTruthy {
                sidebar.send("cancelSearch")
            } else {
                dismissSavedChats()
            }
        case "savedBack": backToSaved()
        case "send": submit()
        case "search": find(value)
        case "searchClosed": search = nil
        case "attach": attach()
        case "dropped": attach((arguments.first?.asList ?? []).compactMap { $0.asString.map { URL(fileURLWithPath: $0) } })
        case "fileRemoved": if let place, history?.savedSource == nil, let id = Int64(value) { attachments.remove(id, from: place) }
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
        case "chatInfo": if let peerId { pages.profile(peerId) }
        case "chatMenu": chatMenu()
        case "chatMute": if let place, history?.savedSource == nil { let _ = engine.peers.togglePeerMuted(peerId: place.peerId, threadId: place.threadId).start() }
        case "chatTopics": if let peerId, history?.savedSource == nil { chats?.enter(.forum(peerId)) }
        case "placeBack": chats?.back()
        default: return pages.handle(name)
        }
        return true
    }

    private func toggleSavedChats() {
        if app.screens["saved-sidebar"] != nil {
            dismissSavedChats()
            return
        }
        guard place == savedRoot || history?.savedSource != nil else { return }
        let peers = savedPeers ?? ClientSavedPeers(account: account, labels: labels, avatars: avatars, manager: app.session.manager)
        guard let sidebar = pages.savedSidebar(peers, open: { [weak self] source in
            self?.openSavedSource(source, peers: peers)
        }, dismiss: { [weak self] in self?.dismissSavedChats() }) else { return }
        savedPeers = peers
        app.place(sidebar, "saved-sidebar")
        app.show(["savedChatsOpen": true])
    }

    private func dismissSavedChats() {
        if history?.savedSource == nil { savedPeers = nil }
        app.place(nil, "saved-sidebar")
        app.show(["savedChatsOpen": false])
    }

    private func openSavedSource(_ source: PeerId, peers: ClientSavedPeers) {
        guard savedPeers === peers, place == savedRoot || history?.savedSource != nil else { return }
        routing.set(nil)
        let location = PeerAndThreadId(peerId: account.peerId, threadId: source.toInt64())
        guard showHistory(location), let opened = history else { return }
        app.window?.send("savedSelected")
        let watch = MetaDisposable()
        savedVisibility.set(watch)
        watch.set((peers.contains(source) |> deliverOnMainQueue).start(next: { [weak self, weak opened] visible in
            guard !visible, let self, let opened, self.history === opened else { return }
            self.backToSaved()
        }))
    }

    private func backToSaved() {
        guard history?.savedSource != nil else { return }
        if !showHistory(savedRoot) { close() }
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

    private func submit() {
        guard let history, history.savedSource == nil, let place else { return }
        let draft = drafts[place] ?? Draft(), formatted = draft.input.formatted
        if let id = draft.edit?.id {
            guard !formatted.text.isEmpty, history.message(id) != nil else { return showDraft() }
            let _ = (engine.messages.requestEditMessage(messageId: id, text: formatted.text, media: .keep, entities: formatted.entities.isEmpty ? nil : TextEntitiesMessageAttribute(entities: formatted.entities), richText: nil, inlineStickers: [:])
                |> deliverOnMainQueue).start(error: { [weak self] _ in self?.failed() })
            drafts[place]?.edit = nil
        } else {
            if let obstacle = obstacle(formatted.text, place) {
                showDraft()
                return app.ask(ClientDialog(text: obstacle, single: true)) { _ in }
            }
            guard let files = attachments.take(place) else { return showDraft() }
            if !files.isEmpty {
                history.send(Attachments.messages(files, caption: formatted.text, entities: formatted.entities, threadId: place.threadId, reply: draft.reply?.id))
            } else if !formatted.text.isEmpty {
                let parts = ClientFormatting.split(formatted)
                if header.isSlow, parts.count + draft.forward.count > 1 {
                    showDraft()
                    return notice(parts.count > 1 ? "SlowMode.TooLong.Error" : "SlowMode.Multiple.Error")
                }
                history.send(parts, reply: draft.reply?.id)
            }
            if !draft.forward.isEmpty { history.forward(draft.forward) { [weak self] in self?.failed() } }
            draftStore.clear(place: place)
            drafts[place] = nil
        }
        history.type(false)
        showDraft()
    }

    private func saved(_ notice: FileSaver.Notice) {
        switch notice {
        case let .stored(file): app.ask(ClientDialog(title: file.lastPathComponent, text: file.path, single: true)) { _ in }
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
        showHeader()
    }

    private func showHeader() {
        guard let place else { return }
        app.show(["chat": ["title": .string(header.title), "status": .string(header.status), "typing": .string(header.typing), "writable": .bool(header.writable), "attachable": .bool(header.attachable), "muted": .bool(header.muted),
                           "closed": .bool(header.isClosed), "start": .bool(offersStart), "forum": .string(place.threadId == nil ? "" : String(place.peerId.toInt64()))]])
    }

    func history(_ history: ClientHistory, newest unread: Int?) {
        guard self.history === history else { return }
        app.show(["newest": unread.map { .int($0) } ?? .null])
    }

    func history(_ history: ClientHistory, open peerId: PeerId) { open(peerId) }

    func history(_ history: ClientHistory, command text: String) { history.send(text, reply: nil) }

    func historyRemoved(_ history: ClientHistory) {
        drafts[history.place] = nil
        attachments.clear(history.place)
        if self.history === history { close() }
    }

    func history(_ history: ClientHistory, visit link: String) {
        if link.hasPrefix(ClientLink.masked) {
            let target = String(link.dropFirst(ClientLink.masked.count))
            guard case .web = ClientRoute(target) else { return app.visit(target) }
            app.ask(ClientDialog(title: labels.text("Chat.Message.OpenLink"), text: target, ok: labels.text("Chat.Message.OpenLink"))) { [weak self] in if $0 == "ok" { self?.app.visit(target) } }
        } else if link.hasPrefix(ClientLink.peer) {
            if let id = Int64(link.dropFirst(ClientLink.peer.count)) { open(PeerId(id)) }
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

    func historyCalls(_ history: ClientHistory) { pages.unavailable() }

    func history(_ history: ClientHistory, press file: ClientItem) {
        if file.isUploading, let message = file.message.flatMap(history.message) {
            guard history.savedSource == nil else { return }
            delete(message, .forLocalPeer)
        } else if let source = media.source(file) {
            saver.press(source)
        }
    }

    func history(_ history: ClientHistory, menu message: Message, asGroup: Bool) {
        let photos = history.albumPhotos(containing: message.id)
        let forward = history.forwardTargets(message.id, asGroup: asGroup)
        let facts = messageFacts(message, message.peers[message.id.peerId], groupPhotos: photos.count, canForward: !forward.isEmpty)
        let reading: Set<String> = ["copyLayout", "copyLink", "forward", "saveFile", "saveImage", "saveAllPhotos"]
        let mutable = history.savedSource == nil
        let supported = mutable ? reading.union(["reply", "edit", "pin", "delete", "unvote", "stopPoll"]) : reading
        app.choose(menus.items("chat.message.menu", facts, supported: supported), reactions: (mutable ? offered(message) : []).map { reaction in
            ["key": .string(ClientReactions.id(reaction)), "emoji": .string(ClientReactions.glyph(reaction)), "alt": "", "stars": false, "selected": .bool(message.effectiveReactions(isTags: message.areReactionsTags(accountPeerId: account.peerId))?.contains { $0.value == reaction && $0.isSelected } == true)]
        }) { [weak self, weak history] in
            guard let self else { return }
            let action = ClientMenus.name($0)
            if !mutable {
                guard let history, self.history === history, supported.contains(action) else { return }
            }
            if action == "react" {
                if let history, let reaction = $0.asList?.last?.asString.flatMap(ClientReactions.reaction) { self.history(history, react: reaction, to: message) }
                return
            }
            if action == "forward" {
                guard let history, self.history === history, !forward.isEmpty, history.forwardTargets(message.id, asGroup: asGroup) == forward else { return }
                let preview = forward.count > 1 ? self.labels.album(photos: photos.count, videos: forward.count - photos.count) : self.labels.preview(message)
                self.carry(forward, preview: preview)
                return
            }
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
        let poll = message.media.lazy.compactMap { $0 as? TelegramMediaPoll }.first.map { ClientPoll($0) }
        let editable = cloud && !service && poll == nil && message.forwardInfo == nil && !message.text.isEmpty
            && (own || (post && channel?.hasPermission(.editAllMessages) == true)) && (post || peer?.id == account.peerId || Int32(Date().timeIntervalSince1970) - message.timestamp < 172_800)
        let pins = channel.map { $0.hasPermission(.pinMessages) } ?? (peer as? TelegramGroup).map { $0.role != .member || $0.defaultBannedRights?.flags.contains(.banPinMessages) != true } ?? true
        return [
            "isPoll": .bool(poll != nil), "poll": poll.map { ["closed": .bool($0.source.isClosed), "quiz": .bool($0.isQuiz), "voted": .bool($0.isVoted), "revotingDisabled": .bool($0.source.revotingDisabled), "canStop": .bool(own && message.forwardInfo == nil), "canViewStats": false, "canDeleteOption": false] } ?? .null,
            "canReply": .bool(cloud && !service && !header.isClosed && peer.map { canSendMessagesToPeer(EnginePeer($0)) } == true), "action": .bool(service), "incoming": .bool(!own),
            "linkKind": cloud && channel != nil ? "channel" : .null, "protected": .bool(guarded), "textLayout": .bool(!message.text.isEmpty), "textCopyAllowed": true, "knownPlainPeer": true,
            "canEdit": .bool(editable), "peerAlive": true, "sameChat": true, "mode": "history", "chatMode": "history", "pinned": .bool(message.tags.contains(.pinned)),
            "pinRule": .string(!cloud || !pins ? "" : channel != nil ? "channel" : peer is TelegramGroup ? "group" : peer?.id == account.peerId ? "self" : "user"),
            "forward": canForward ? ["submenu": false] : .null, "canDelete": .bool(deletable(message, peer)), "translations": [:], "untranslated": [], "emojiPacks": 0, "groupPhotos": .int(groupPhotos), "views": 0,
            "media": item.map { $0.isGuarded || $0.kind == .sticker } ?? true ? .null : ["kind": item?.kind == .photo ? "image" : "file"],
            "failed": .bool(message.flags.contains(.Failed)), "unsent": .bool(message.flags.contains(.Unsent)), "sending": .bool(message.flags.contains(.Sending)),
        ]
    }

    private func deletable(_ message: Message, _ peer: Peer?) -> Bool {
        guard let channel = peer as? TelegramChannel, message.id.namespace == Namespaces.Message.Cloud else { return true }
        return message.author?.id == account.peerId || channel.hasPermission(.deleteAllMessages)
    }

    private func revocable(_ message: Message, _ peer: Peer?) -> Bool {
        guard message.id.namespace == Namespaces.Message.Cloud, peer?.id != account.peerId else { return false }
        if let group = peer as? TelegramGroup { return message.author?.id == account.peerId || group.role != .member }
        return (peer as? TelegramUser).map { $0.botInfo == nil } ?? false
    }

    private func delete(_ message: Message, _ type: InteractiveMessagesDeletionType) {
        let _ = engine.messages.deleteMessagesInteractively(messageIds: [message.id], type: type).start(completed: { [attachments] in attachments.forget(message.media) })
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
            let update: PinnedMessageUpdate = message.tags.contains(.pinned) ? .clear(id: id) : .pin(id: id, silent: true, forThisPeerOnlyIfPossible: false)
            let _ = (engine.messages.requestUpdatePinnedMessage(peerId: id.peerId, update: update) |> deliverOnMainQueue).start(error: { [weak self] _ in self?.failed() })
        case "saveFile", "saveImage": if let source = media.item(message).flatMap(media.source) { saver.saveAs(source) }
        case "unvote":
            vote([], message) { [weak self] _ in self?.failed() }
        case "stopPoll":
            let kind = message.media.contains { ($0 as? TelegramMediaPoll).map { ClientPoll($0).isQuiz } == true } ? "Quiz" : "Poll"
            app.ask(ClientDialog(title: labels.text("Chat.\(kind).Stop.Confirm.Header"), text: labels.text("Chat.\(kind).Stop.Confirm.Text"), ok: labels.text("Chat.\(kind).Stop"), destructive: true)) { [weak self] in
                guard let self, $0 == "ok" else { return }
                let _ = (self.app.sample ? ClientSample.close(self.account.postbox, id) : self.engine.messages.requestClosePoll(messageId: id)).start()
            }
        case "delete":
            let peer = message.peers[id.peerId], shared = revocable(message, peer), channel = peer is TelegramChannel
            let dialog = ClientDialog(text: app.strings.formatted("Chat.Confirm.DeleteMessages1", [1]) ?? "", ok: labels.text("Message.Context.Delete"), cancel: labels.text("Alert.Cancel"),
                                      third: shared ? labels.text("Chat.Confirm.DeleteMessagesForEveryone") : "", destructive: true)
            app.ask(dialog) { [weak self] answer in
                guard let self, answer != "cancel" else { return }
                self.delete(message, answer == "third" || channel ? .forEveryone : .forLocalPeer)
            }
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
        guard place.savedSource(own: account.peerId) == nil else { return }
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
        guard let place, let peerId, history?.savedSource == nil else { return }
        guard place.threadId == nil else { return rowMenu(place) }
        chat(peerId) { [weak self] chat in
            guard let self else { return }
            let own = peerId == self.account.peerId, kind = self.labels.kind(chat.peer), user = chat.peer as? TelegramUser
            var peer: [String: Value] = ["user": .bool(user != nil), "me": .bool(own), "bot": .bool(user?.botInfo != nil), "clearHistory": .bool(kind != "channel"), "kind": .string(kind)]
            if let timer = chat.timer, kind == "user" || (chat.peer as? TelegramChannel)?.hasPermission(.deleteAllMessages) == true || owned(chat.peer) {
                peer["timer"] = ["selected": .int(Int(timer)), "values": .list([0, 86400, 604_800, 2_678_400].map { ["value": .int($0), "label": .string(self.labels.span(Int32($0)))] })]
            }
            let facts: [String: Value] = ["mode": "history", "locationPeer": true, "muted": own ? .null : .bool(chat.muted), "peer": .record(LoomRecord(peer))]
            self.app.choose(self.menus.items("chat.actions.menu", facts, supported: ["notifications", "timer", "clearHistory", "leave"])) { [weak self] in self?.perform($0, peerId, chat) }
        }
    }

    private func perform(_ pick: Value, _ id: PeerId, _ chat: ChatFacts) {
        let amount = Int32(clamping: pick.asList?.dropFirst().first?.asInt ?? 0)
        switch ClientMenus.name(pick) {
        case "pin":
            let _ = (engine.peers.toggleItemPinned(location: (chats?.folder?.id).map { .filter($0) } ?? .group(chat.archived ? Namespaces.PeerGroup.archive : .root), itemId: .peer(id)) |> deliverOnMainQueue).start(next: { [weak self] result in
                if case let .limitExceeded(_, limit) = result, let self { self.app.ask(ClientDialog(text: self.labels.text("Premium.Limit.Pin.Info", String(limit), String(limit * 2)).replacingOccurrences(of: "**", with: ""), single: true)) { _ in } }
            })
        case "mute", "notifications": let _ = engine.peers.togglePeerMuted(peerId: id, threadId: nil).start()
        case "muteFor": let _ = engine.peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: amount).start()
        case "read", "unread": let _ = engine.messages.togglePeersUnreadMarkInteractively(peerIds: [id], setToValue: ClientMenus.name(pick) == "unread").start()
        case "archive": let _ = engine.peers.updatePeersGroupIdInteractively(peerIds: [id], groupId: chat.archived ? .root : .archive).start()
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
        savedVisibility.set(nil)
        history?.type(false)
        history = nil
        dismissSavedChats()
        keyboard = nil
        chats?.select(nil)
        pages.location.set(.single([:]))
        app.show(["chat": .null, "keyboard": .null, "saved": false, "savedThread": false])
    }
}
