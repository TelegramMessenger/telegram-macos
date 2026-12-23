import CLoomHost
import ClientDownloads
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientStories {
    static let width: CGFloat = 300
    private static let height: CGFloat = 66
    private static let offered: Set<String> = ["openChat", "openProfile", "archive", "unarchive"]

    let strip: Screen
    private(set) var viewer: ClientStoryViewer?
    private(set) var entries: [StoryStripEntry] = []
    private unowned let app: ClientApp
    private let account: Account
    private let engine: TelegramEngine
    private let media: ClientMedia
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let stage: Screen
    private let exits: ClientStoryViewer.Exits
    private let watching = MetaDisposable()
    private let opening = MetaDisposable()
    private let loadingMedia = MetaDisposable()
    private var awaited: StoryContentContext?
    private var place: Bool?
    private var hasMore = false
    private var chosen: PeerId?
    private var loading: PeerId?
    private var patience: ClientTimer?
    private var deadline: ClientTimer?

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, media: ClientMedia, labels: ClientLabels, avatars: ClientAvatars, chat: @escaping (PeerId) -> Void, profile: @escaping (PeerId) -> Void, save: @escaping (DownloadSource) -> Void) throws {
        (self.app, self.account, self.engine, self.media, self.labels, self.avatars) = (app, account, engine, media, labels, avatars)
        var closed: () -> Void = {}, offer: ([Value]) -> Void = { _ in }
        exits = ClientStoryViewer.Exits(chat: chat, profile: profile, save: save, closed: { closed() })
        stage = try app.screen("stories.viewer.stage", libraries: { _ in })
        strip = try app.screen("chatlist.stories-strip", background: "#00000000", state: ["progress": 1], libraries: { libraries in
            libraries.implementAction("ui.menu") { arguments, _ in offer(arguments.count > 1 ? arguments[1].asList ?? [] : []) }
        })
        closed = { [weak self] in self?.closed() }
        offer = { [weak self] in self?.offer($0) }
        strip.draw { [weak strip] name, canvas, rect in
            let parts = name.split(separator: ":")
            return parts.count == 3 && parts[0] == "story-strip-avatar" && avatars.draw("peer:" + parts[2], canvas, rect, on: strip)
        }
        strip.emitted = { [weak self] name, arguments in self?.handle(name, arguments.first?.asString ?? "") ?? false }
        app.place(strip, "stories")
        show(.all)
    }

    deinit { shutdown() }

    func shutdown() {
        watching.dispose()
        opening.dispose()
        loadingMedia.dispose()
        viewer?.close()
    }

    func show(_ place: ClientPlace) {
        let isArchive: Bool?
        switch place {
        case .folder: isArchive = false
        case .archive: isArchive = true
        case .forum: isArchive = nil
        }
        guard isArchive != self.place else { return }
        self.place = isArchive
        cancel()
        guard let isArchive else {
            watching.set(nil)
            return fill([])
        }
        watching.set((engine.messages.storySubscriptions(isHidden: isArchive) |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0) }))
    }

    func more() {
        guard hasMore, let place else { return }
        (place ? account.hiddenStorySubscriptionsContext : account.filteredStorySubscriptionsContext)?.loadMore()
    }

    func open(_ id: PeerId) {
        guard viewer == nil, let place else { return }
        cancel()
        chosen = id
        patience = ClientTimer(0.2, repeats: false) { [weak self] in self?.wait(for: id) }
        let content = StoryContentContextImpl(source: source, order: StorySubscriptionOrder(document: stage.document, fixedSubscriptionOrder: []), isHidden: place, focusedPeerId: id, singlePeer: false)
        awaited = content
        opening.set((content.state |> take(1) |> deliverOnMainQueue).start(next: { [weak self] in self?.prepare($0.slice) }))
    }

    private func prepare(_ slice: StoryContentContextState.FocusedSlice?) {
        guard let slice else { return cancel() }
        let box = account.postbox.mediaBox
        guard let info = storyPreloadInfos([(slice.mediaPeer, slice.item.storyItem)], preferHighQualityStories: slice.additionalPeerData.preferHighQualityStories).first else { return present() }
        deadline = ClientTimer(4, repeats: false) { [weak self] in self?.present() }
        loadingMedia.set((storyMediaPreload(status: storyMediaStatus(info.media, mediaBox: box), fetch: storyMediaFetch(info, mediaBox: box)) |> deliverOnMainQueue).start(completed: { [weak self] in self?.present() }))
    }

    private func present() {
        guard let content = awaited else { return }
        cancel()
        do {
            media.stop()
            let made = try ClientStoryViewer(app, content: content, account: account, engine: engine, media: media, labels: labels, avatars: avatars, stage: stage.runtime, exits: exits)
            viewer = made
            app.window?.unfocus()
            app.window?.keyScreen = { [weak made] in made?.keyScreen }
            app.place(made.screen, "story")
            app.show(["story": true])
            made.screen.send("appear")
        } catch {
            Log.warn("\(error)")
        }
    }

    private func closed() {
        viewer = nil
        app.window?.keyScreen = nil
        app.place(nil, "story")
        app.show(["story": .null])
    }

    private func cancel() {
        opening.set(nil)
        loadingMedia.set(nil)
        (awaited, patience, deadline, chosen) = (nil, nil, nil, nil)
        wait(for: nil)
    }

    private func wait(for id: PeerId?) {
        guard loading != id else { return }
        loading = id
        render(isAnimated: false)
    }

    private var source: StoryContentSource {
        let engine = engine, box = account.postbox.mediaBox
        return StoryContentSource(account: account, engine: engine, prefersHighQuality: .single(false), subscriptions: { engine.messages.storySubscriptions(isHidden: $0, tempKeepNewlyArchived: true) },
                                  refresh: { engine.messages.refreshStories(peerId: $0, ids: $1) }, preload: { storyMediaFetch($0, mediaBox: box) })
    }

    private func apply(_ stories: EngineStorySubscriptions) {
        let own = place == false ? stories.accountItem.flatMap { $0.storyCount > 0 ? $0 : nil } : nil
        hasMore = stories.hasMoreToken != nil
        fill(StoryStripEntry.all(stories, account: own, showsAddStory: false, accountTitle: labels.text("StoryList.MyStory"), title: labels.compact))
        if CGFloat(entries.count) * 70 < Self.width * 10 { more() }
    }

    private func fill(_ entries: [StoryStripEntry]) {
        let isAnimated = !self.entries.isEmpty
        self.entries = entries
        entries.forEach { _ = avatars.name($0.story.peer._asPeer()) }
        render(isAnimated: isAnimated)
    }

    private func render(isAnimated: Bool) {
        let scale = Screen.scale, layout = StoryStripLayout(count: entries.count, total: entries.count, compact: entries.count, hasAccount: entries.first?.mine == true, size: CGSize(width: Self.width, height: Self.height), progress: 1, scale: CGFloat(scale))
        strip.show([
            "stories": .list(entries.prefix(256).enumerated().map { $0.element.record(layout, at: $0.offset, isLoading: loading == $0.element.story.peer.id) }),
            "stripWidth": .double(Double(layout.width)), "stripHeight": .double(Double(Self.height)), "smoothText": .bool(scale == 1), "backingScale": .double(scale), "systemScale": .double(scale), "animated": .bool(isAnimated),
        ])
        app.show(["stories": entries.isEmpty ? .null : ["width": .double(Double(layout.width)), "height": .double(Double(Self.height))]])
    }

    private func handle(_ name: String, _ id: String) -> Bool {
        switch name {
        case "open": if let entry = entries.first(where: { $0.id == id }) { open(entry.story.peer.id) }
        case "menu":
            guard let entry = entries.first(where: { $0.id == id }) else { return true }
            chosen = entry.story.peer.id
            strip.send("storyMenuItems", [entry.menu(account: account.peerId)])
        case "storyMenuSelection": if let peer = entries.first(where: { $0.story.peer.id == chosen })?.story.peer { perform(id, peer) }
        default: return false
        }
        return true
    }

    private func offer(_ items: [Value]) {
        let choices = strip.value("storyMenuChoices").asList ?? []
        app.choose(items.filter { item in
            guard let index = item.fields?["id"]?.asInt, choices.indices.contains(index), let name = choices[index].asString else { return false }
            return Self.offered.contains(name)
        }) { [weak strip] in strip?.send("storyMenuPick", [$0]) }
    }

    private func perform(_ action: String, _ peer: EnginePeer) {
        switch action {
        case "openChat": exits.chat(peer.id)
        case "openProfile": exits.profile(peer.id)
        case "archive", "unarchive":
            engine.peers.updatePeerStoriesHidden(id: peer.id, isHidden: action == "archive")
            app.toast(labels.text(action == "archive" ? "StoryList.TooltipArchive" : "StoryList.TooltipUnarchive", labels.compact(peer._asPeer())))
        default: break
        }
    }
}
