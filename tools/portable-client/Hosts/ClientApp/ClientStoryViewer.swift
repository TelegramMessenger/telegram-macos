import CLoomHost
import ClientDownloads
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientStoryViewer {
    struct Exits {
        let chat: (PeerId) -> Void
        let profile: (PeerId) -> Void
        let save: (DownloadSource) -> Void
        let closed: () -> Void
    }

    private struct Facts: Equatable {
        var isActive = true
        var hasMenu = false
        var hasDialog = false
        var isPressed = false
        var isHeld = false
        var isSeeking = false
        var isTurning = false
        var isPaused = true
        var isMuted = false
    }

    private static let still = "client-story:"
    private static let offered: Set<String> = ["copyLink", "save", "archive", "unarchive"]

    let screen: Screen
    private unowned let app: ClientApp
    private let content: StoryContentContext
    private let account: Account
    private let engine: TelegramEngine
    private let library: ClientMedia
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let stage: LoomRuntime
    private let source = ClientSource(.null)
    private let exits: Exits
    private let watching = MetaDisposable()
    private let requests = DisposableSet()
    private var pages: [ClientStoryPage] = []
    private var current: ClientStoryPage?
    private var facts = Facts()
    private var published = Value.null
    private var isClosed = false

    init(_ app: ClientApp, content: StoryContentContext, account: Account, engine: TelegramEngine, media: ClientMedia, labels: ClientLabels, avatars: ClientAvatars, stage: LoomRuntime, exits: Exits) throws {
        (self.app, self.content, self.account, self.engine, library, self.labels, self.avatars, self.stage, self.exits) = (app, content, account, engine, media, labels, avatars, stage, exits)
        var receive: ([Value]) -> Void = { _ in }, done: () -> Void = {}
        let source = source
        screen = try app.screen("stories.viewer", background: "#00000000", state: ["session": "stories"], libraries: { libraries in
            libraries.implementSource("stories.viewer") { _, _, emit in source.attach(emit) }
            libraries.implementAction("ui.publish") { arguments, _ in receive(arguments.first?.asList ?? []) }
            libraries.implementAction("ui.done") { _, _ in done() }
        })
        receive = { [weak self] in self?.receive($0) }
        done = { [weak self] in DispatchQueue.main.async { self?.finish() } }
        screen.embedded = { [weak self] name in self?.pages.first { $0.name == name }?.screen }
        screen.draw { [weak self] in self?.draw($0, $1, $2) ?? false }
        screen.resized = { [weak self] size in
            self?.pages.forEach { $0.place(size) }
            self?.publish()
        }
        watching.set((content.state |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0) }))
    }

    deinit { close() }

    static func key(_ id: StoryId) -> String { "\(id.peerId.toInt64()).\(id.id)" }

    var keyScreen: Screen? { current?.screen }
    var media: ClientStoryMedia? { current?.media }
    var focused: StoryId? { content.stateValue?.slice?.mediaId }
    var isPaused: Bool { facts.isPaused }

    func escape() { screen.send("escape") }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        watching.dispose()
        requests.dispose()
        pages.forEach { $0.close() }
    }

    private func finish() {
        guard !isClosed else { return }
        close()
        exits.closed()
    }

    private func apply(_ state: StoryContentContextState) {
        guard !isClosed else { return }
        guard let slice = state.slice else {
            if current == nil { finish() } else { screen.send("requestClose") }
            return
        }
        if current == nil {
            guard let page = page(ClientStoryPage.prefix + "1", slice) else { return finish() }
            (pages, current) = ([page], page)
        } else if let current, let shown = [slice, state.nextSlice, state.previousSlice].compactMap({ $0 }).first(where: { $0.peer.id == current.slice?.peer.id }) {
            current.show(shown)
        }
        run(isAnimated: false)
        publish()
    }

    private func page(_ name: String, _ slice: StoryContentContextState.FocusedSlice?) -> ClientStoryPage? {
        do {
            let page = try ClientStoryPage(name, app, stage: stage, media: library, labels: labels, avatars: avatars)
            page.happened = { [weak self, weak page] in if let page { self?.handle($0, $1, from: page) } }
            page.place(app.window?.viewport ?? .zero)
            page.set(ClientStoryPage.Mode(isMuted: facts.isMuted), isAnimated: false)
            page.show(slice)
            return page
        } catch {
            Log.warn("\(error)")
            return nil
        }
    }

    private func change(isAnimated: Bool = true, _ body: (inout Facts) -> Void) {
        let old = facts
        body(&facts)
        guard old != facts else { return }
        run(isAnimated: isAnimated)
        publish()
    }

    private func run(isAnimated: Bool) {
        for page in pages {
            let isCurrent = page === current && page.slice?.mediaId == focused
            page.set(ClientStoryPage.Mode(isPaused: facts.isPaused || isClosed, isHeld: facts.isHeld, isCurrent: isCurrent, isMuted: facts.isMuted), isAnimated: isAnimated)
        }
    }

    private func publish() {
        guard !isClosed, let current else { return }
        let state = content.stateValue, slice = state?.slice, size = app.window?.viewport ?? screen.viewport, box = current.container
        let value: Value = .record([
            "ready": true, "story": slice.map { .string(Self.key($0.mediaId)) } ?? .null, "highQuality": .bool(slice?.additionalPeerData.preferHighQualityStories == true),
            "windowIsKey": .bool(facts.isActive), "isPressed": .bool(facts.isPressed || facts.isHeld), "isMagnified": false, "isSeeking": .bool(facts.isSeeking),
            "viewportWidth": .double(Double(size.width)), "viewportHeight": .double(Double(size.height)), "contentWidth": .double(Double(current.box.width)), "storyBottom": .double(Double(current.box.maxY)),
            "itemAfter": .bool(slice?.nextItemId != nil), "itemBefore": .bool(slice?.previousItemId != nil), "hasNextSlice": .bool(state?.nextSlice != nil), "hasPrevSlice": .bool(state?.previousSlice != nil),
            "hasMenu": .bool(facts.hasMenu), "hasPopover": false, "inTransition": .bool(facts.isTurning), "isNotMainScreen": .bool(facts.hasMenu || facts.hasDialog), "hasModal": .bool(facts.hasDialog),
            "hasOverlayModal": .bool(facts.hasDialog), "hasReactions": false, "reactionsWidth": 0, "reactionsHeight": 0, "hasLikePanel": false, "likesWidth": 0, "likesHeight": 0,
            "isInputFocused": false, "isTextEmpty": true, "isLive": false, "isRecording": false, "isOwnStory": .bool(slice?.peer.id == account.peerId), "hasStory": .bool(current.slice != nil),
            "hasInput": false, "ownGroup": .bool(slice?.peer.id == account.peerId), "isChannel": .bool(slice.map { $0.peer._asPeer() is TelegramChannel && !labels.isGroup($0.peer._asPeer()) } ?? false),
            "prevPreview": preview(state?.previousSlice), "nextPreview": preview(state?.nextSlice),
            "stageBox": .list([box.minX, box.minY, box.width, box.height].map { .double(Double($0)) }),
        ])
        guard value != published else { return }
        published = value
        source.send(value)
        loom_host_redraw()
    }

    private func preview(_ slice: StoryContentContextState.FocusedSlice?) -> Value {
        guard let slice else { return .null }
        let peer = slice.peer._asPeer()
        return ["peerId": .string(String(peer.id.toInt64())), "title": .string(labels.compact(peer)), "avatar": .string(avatars.name(peer)), "mediaKey": .string(Self.still + Self.key(slice.mediaId))]
    }

    private func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard name.hasPrefix(Self.still) else { return avatars.draw(name, canvas, rect, on: screen) }
        let state = content.stateValue
        if let slice = [state?.previousSlice, state?.nextSlice].compactMap({ $0 }).first(where: { Self.still + Self.key($0.mediaId) == name }) { ClientStoryMedia.preview(slice, library.pictures)?.fill(canvas, rect) }
        return true
    }

    private func receive(_ values: [Value]) {
        guard !isClosed, let action = values.first?.asString else { return }
        let first = values.dropFirst().first, isAnimated = values.count > 2 && values.last?.isTruthy == true
        switch action {
        case "previous", "next": content.navigate(navigation: .item(action == "previous" ? .previous : .next))
        case "previousPeer", "nextPeer": content.navigate(navigation: .peer(action == "previousPeer" ? .previous : .next))
        case "openPage": if let name = first?.asString { open(name, back: values.last?.isTruthy == true) }
        case "showPage":
            guard let page = pages.first(where: { $0.name == first?.asString }) else { return }
            pages.filter { $0 !== page }.forEach { $0.close() }
            (pages, current) = ([page], page)
            if let slice = content.stateValue?.slice, slice.peer.id == page.slice?.peer.id { page.show(slice) }
            run(isAnimated: false)
            publish()
        case "restart": current?.media?.restart()
        case "read": if let id = focused, first?.asString == Self.key(id) { content.markAsSeen(id: id) }
        case "caption": current?.openCaption(first?.isTruthy == true, isAnimated: isAnimated)
        case "pause": change(isAnimated: isAnimated) { $0.isPaused = first?.isTruthy == true }
        case "transition": change { $0.isTurning = first?.isTruthy == true }
        case "dragStage": current?.drag(first?.asDouble ?? 0, settles: isAnimated)
        case "overlays":
            let window = app.window
            change {
                $0.isActive = ClientPresence.isWindowActive
                $0.hasMenu = window?.value("menu") != .null
                $0.hasDialog = window?.value("dialog") != .null
            }
        default: break
        }
    }

    private func open(_ name: String, back: Bool) {
        let state = content.stateValue
        guard let page = page(name, back ? state?.previousSlice : state?.nextSlice) else { return }
        pages.append(page)
        current = page
        change { $0.isTurning = true }
        run(isAnimated: false)
        publish()
    }

    private func handle(_ name: String, _ arguments: [Value], from page: ClientStoryPage) {
        guard !isClosed, page === current else { return }
        let first = arguments.first
        switch name {
        case "mediaPhase": if let key = page.key, let first { screen.send("mediaPhase", [first, .string(key)]) }
        case "storyKey": press(first?.asString ?? "", isRepeat: arguments.last?.isTruthy == true)
        case "outside": screen.send("backdropTap")
        case "outsideHover": screen.runtime.set("hoveredZone", first?.isTruthy == true ? "leftTop" : "")
        case "prev", "next": screen.send("advanceStory", [.bool(name == "prev")])
        case "captionToggle": screen.send("captionToggle")
        case "down": change { $0.isPressed = true }
        case "longDown": change { $0.isHeld = true }
        case "up": change { ($0.isPressed, $0.isHeld) = (false, false) }
        case "seekStart": change { $0.isSeeking = true }
        case "seekFinish": change { $0.isSeeking = false }
        case "seek": if let share = first?.asDouble { page.media?.seek(share) }
        case "mute": change { $0.isMuted.toggle() }
        case "noSound": screen.send("showTooltip", [["kind": "custom", "argument": .string(labels.text("Story.Controls.VideoNoSound")), "animation": "menu_speaker_muted"]])
        case "privacy": if let slice = page.slice { showPrivacy(slice) }
        case "author": if let peer = page.slice?.mediaPeer { showAuthor(peer) }
        case "date": if let id = first?.asString.flatMap(Int64.init) { leave { $0.chat(PeerId(id)) } }
        case "more", "rightDown": if let slice = page.slice { showMenu(slice) }
        case "captionLink": if let link = first?.asString { follow(link) }
        default: break
        }
    }

    private func press(_ key: String, isRepeat: Bool) {
        guard key == "space" else { return _ = screen.send("key", [.string(key)]) }
        guard !isRepeat else { return }
        screen.send("key", ["space"])
        screen.send("key", ["spaceUp"])
    }

    private func leave(_ go: (Exits) -> Void) {
        finish()
        go(exits)
    }

    private func follow(_ link: String) {
        let peers = [ClientLink.peer, ClientLink.name, ClientLink.masked]
        guard let kind = peers.first(where: link.hasPrefix) else { return link.contains("://") ? app.visit(link) : () }
        let target = String(link.dropFirst(kind.count))
        switch kind {
        case ClientLink.peer: if let id = Int64(target) { leave { $0.profile(PeerId(id)) } }
        case ClientLink.name: leave { [app] _ in app.visit("https://t.me/" + target) }
        default: app.askToVisit(target)
        }
    }

    private func showPrivacy(_ slice: StoryContentContextState.FocusedSlice) {
        guard slice.peer.id != account.peerId else { return }
        let story = slice.item.storyItem
        screen.send("showTooltip", [["kind": "privacy", "argument": .string(labels.compact(slice.peer._asPeer())), "closeFriends": .bool(story.isCloseFriends), "contacts": .bool(story.isContacts)]])
    }

    private func showAuthor(_ peer: EnginePeer) {
        guard peer.id != account.peerId else { return leave { $0.profile(peer.id) } }
        requests.add((engine.data.get(TelegramEngine.EngineData.Item.Peer.AboutText(id: peer.id)) |> deliverOnMainQueue).start(next: { [weak self] about in
            guard let self, !self.isClosed else { return }
            var text = ""
            if case let .known(value) = about { text = value ?? "" }
            let isChannel = peer._asPeer() is TelegramChannel && !self.labels.isGroup(peer._asPeer())
            self.offer("planAvatarMenu", "avatarMenuRows", ["title": .string(self.labels.person(peer._asPeer())), "username": peer.addressName.map { .string($0) } ?? .null, "about": .string(text), "isChannel": .bool(isChannel)],
                       ["profile", "username", "about", "chat"]) { [weak self] action in self?.leave { action == "chat" ? $0.chat(peer.id) : $0.profile(peer.id) } }
        }))
    }

    private func showMenu(_ slice: StoryContentContextState.FocusedSlice) {
        let story = slice.item.storyItem, peer = slice.peer._asPeer(), channel = peer as? TelegramChannel, isMine = peer.id == account.peerId
        let file = isMine || !story.isForwardingDisabled ? original(slice) : nil
        let isArchived = (peer as? TelegramUser)?.storiesHidden ?? channel?.storiesHidden ?? false
        offer("planStoryMenu", "storyMenuRows", [
            "mine": .bool(isMine), "copy": .bool(slice.item.canCopyLink), "share": false, "stats": false, "live": false, "highQuality": false, "protected": .bool(story.isForwardingDisabled),
            "hasMedia": .bool(file != nil), "service": .bool(slice.peer.isService), "channel": .bool(channel != nil), "post": false, "pinned": .bool(story.isPinned), "archived": .bool(isArchived), "delete": false, "ownItem": .bool(story.isMy),
        ], Self.offered) { [weak self] action in self?.perform(action, slice, file) }
    }

    private func offer(_ plan: String, _ result: String, _ facts: LoomRecord, _ supported: Set<String>, _ done: @escaping (String) -> Void) {
        screen.runtime.set(result, .null)
        guard screen.send(plan, [.record(facts)]) else { return }
        app.choose(ClientMenus.kept(screen.runtime.value(of: result)?.asList ?? [], supported)) { done($0.asString ?? "") }
    }

    private func original(_ slice: StoryContentContextState.FocusedSlice) -> DownloadSource? {
        ClientStoryMedia.original(slice).map { DownloadSource($0.resource.resource, name: $0.name, fetch: $0.resource.fetch(account.postbox.mediaBox)) }
    }

    private func perform(_ action: String, _ slice: StoryContentContextState.FocusedSlice, _ file: DownloadSource?) {
        let peer = slice.peer
        switch action {
        case "copyLink":
            requests.add((engine.messages.exportStoryLink(peerId: peer.id, id: slice.item.storyItem.id) |> deliverOnMainQueue).start(next: { [weak self] link in
                guard let self, !self.isClosed, let link, Screen.copy(link) else { return }
                self.screen.send("showTooltip", [["kind": "linkCopied"]])
            }))
        case "save":
            guard let file else { return }
            requests.add((engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> deliverOnMainQueue).start(next: { [weak self] own in
                guard let self, !self.isClosed else { return }
                if peer.id == self.account.peerId || own?.isPremium == true { self.exits.save(file) } else { self.screen.send("showTooltip", [["kind": "saveToGalleryPremium"]]) }
            }))
        case "archive", "unarchive":
            engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: action == "archive")
            screen.send("showTooltip", [["kind": .string(action), "argument": .string(labels.compact(peer._asPeer()))]])
        default: break
        }
    }
}
