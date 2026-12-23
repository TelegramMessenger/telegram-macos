import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientNews {
    struct Post {
        let key: String
        let channel: TelegramChannel
        let target: MessageId
        let body: Message
        let date: Int32

        static func resolve(_ entries: [EngineFeedEntry], in resolved: NewsResolvedMessages, hidden: Set<PeerId>, settings: ContentSettings) -> [Post] {
            var seen = Set<String>()
            return entries.compactMap { entry in
                guard !hidden.contains(entry.peerId), let channel = resolved.peers[entry.peerId] as? TelegramChannel,
                      case .broadcast = channel.info, channel.participationStatus != .kicked,
                      channel.participationStatus == .member || channel.flags.contains(.isInNews) || channel.addressName != nil,
                      channel.restrictionText(platform: "all", contentSettings: settings) == nil,
                      !channel.hasSensitiveContent(platform: "all", contentSettings: settings) else { return nil }
                let items = entry.messageIds.compactMap { $0.peerId == entry.peerId ? resolved.messages[$0] : nil }
                guard let first = items.first, !items.contains(where: { message in
                    if message.isSensitiveContent(platform: "all", contentSettings: settings) || message.media.contains(where: { $0 is TelegramMediaAction }) { return true }
                    return message.restrictedContentAttribute?.rules.contains(where: {
                        $0.appliesTo(platform: "all", contentSettings: settings) && !settings.ignoreContentRestrictionReasons.contains($0.reason)
                    }) == true
                }) else { return nil }
                let key = newsPostIdentity(entry)
                guard seen.insert(key).inserted else { return nil }
                return Post(key: key, channel: channel, target: first.id, body: items.first { !$0.text.isEmpty } ?? first, date: entry.position.date)
            }
        }
    }

    private struct Page {
        let entries: [EngineFeedEntry]
        let loading: Bool
        let failed: Bool
        let more: Bool
    }

    let screen: Screen
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let sample: Postbox?
    private let hidden: Signal<Set<PeerId>, NoError>
    private let access = MetaDisposable()
    private let content = MetaDisposable()
    private let opening = MetaDisposable()
    private var recommended: ForYouFeedContext?
    private var subscriptions: AddedFeedContext?
    private var added = false
    private var selected = false
    private var available = false
    private var visible = true
    private var shown: [String: MessageId] = [:]

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, labels: ClientLabels, avatars: ClientAvatars, access state: Signal<NewsFeedAvailability, NoError>, open: @escaping (MessageId) -> Void) throws {
        self.engine = engine
        self.labels = labels
        self.avatars = avatars
        self.sample = app.sample ? account.postbox : nil
        hidden = HiddenChatsStorage.settings(postbox: account.postbox, userId: account.peerId, accountManager: app.session.manager)
            |> map { Set($0.peerIds) } |> distinctUntilChanged
        screen = try app.screen("client.news", background: "card", state: ["language": .string(ClientLanguage.system.code)]) { _ in }
        avatars.attach(screen)
        screen.emitted = { [weak self] name, args in
            guard let self, self.visible, self.available else { return false }
            switch name {
            case "newsTab":
                guard let tab = args.first?.asString, tab == "added" || tab == "forYou" else { return false }
                self.selected = true
                let next = tab == "added"
                if next != self.added {
                    self.select(added: next)
                    if self.sample == nil { _ = self.engine.feed.setSelectedTab(openAdded: next).startStandalone() }
                }
            case "newsMore":
                if self.added { self.subscriptions?.loadOlder() } else { self.recommended?.loadMore() }
            case "newsRefresh", "newsRetry":
                if self.sample != nil {
                    self.select(added: self.added)
                } else if self.added {
                    if name == "newsRetry" || self.shown.isEmpty { self.subscriptions?.reload() } else { self.subscriptions?.loadNewer(force: true) }
                } else if name == "newsRetry" {
                    self.recommended?.loadMore()
                } else {
                    self.recommended?.refresh()
                }
            case "newsOpen":
                if let key = args.first?.asString, let message = self.shown[key] { open(message) }
            default: return false
            }
            return true
        }
        if app.sample {
            update(.available, added: false)
        } else {
            access.set((combineLatest(state, engine.feed.settings()) |> deliverOnMainQueue).start(next: { [weak self] value, settings in
                self?.update(value, added: settings?.openAdded)
            }))
        }
    }

    deinit {
        access.dispose()
        opening.dispose()
        content.dispose()
    }

    private func update(_ value: NewsFeedAvailability, added: Bool?) {
        guard value == .available else {
            available = false
            opening.set(nil)
            content.set(nil)
            recommended = nil
            subscriptions = nil
            shown.removeAll()
            screen.show(["access": value == .needsPremium ? "premium" : "unavailable", "posts": [], "loading": false, "more": false, "failed": false])
            return
        }
        let first = !available
        available = true
        if let added, !selected {
            selected = true
            if first || self.added != added { select(added: added) }
        } else if first {
            select(added: self.added)
        }
        if first, sample == nil { _ = engine.feed.refreshSettings().startStandalone() }
    }

    func pause() {
        visible = false
        stopReading()
    }

    func resume() {
        visible = true
        if available { select(added: added) }
    }

    private func stopReading() {
        opening.set(nil)
        content.set(nil)
        if !added, !shown.isEmpty { recommended?.noteShown(at: Date().timeIntervalSince1970) }
        shown.removeAll()
    }

    private func pages() -> Signal<Page, NoError> {
        if let sample {
            var query = ClientSearchQuery()
            query.source = "channels"
            return ClientSample.search(sample, query, after: nil) |> map { result in
                let entries = result.messages.map { message in
                    EngineFeedEntry(position: EngineFeedPosition(date: message.timestamp, peerId: message.id.peerId, id: message.id.id),
                                    messageIds: [message.id], groupingKey: message.groupingKey)
                }
                return Page(entries: entries, loading: false, failed: false, more: false)
            }
        }
        if added {
            subscriptions?.revalidate()
            let feed = subscriptions ?? engine.feed.addedFeedContext(filterId: 0, requestsHeld: false)
            subscriptions = feed
            return feed.state |> map { state in
                Page(entries: state.entries, loading: state.isLoadingInitial || state.isLoadingNewer || state.isLoadingOlder,
                     failed: state.hasError, more: state.hasOlder)
            }
        }
        let feed = recommended ?? engine.feed.forYouFeedContext(requestsHeld: false)
        recommended = feed
        let snapshot = feed.state |> filter { $0.didLoadSnapshot } |> take(1) |> deliverOnMainQueue
        opening.set(snapshot.start(next: { [weak feed] _ in
            guard let feed else { return }
            let state = feed.currentState
            guard state.items.contains(where: { if case .post = $0 { return true } else { return false } }),
                  case .replace = NewsForYouOpening.action(lastShown: state.lastShownTime, now: Date().timeIntervalSince1970, returning: false) else { return }
            feed.refreshReplacing { _ in }
        }))
        return feed.state |> map { state in
            let entries = state.items.compactMap { item -> EngineFeedEntry? in
                if case let .post(entry) = item { return entry }
                return nil
            }
            return Page(entries: entries, loading: !state.didLoadSnapshot || state.isRefreshing || state.isLoadingMore,
                        failed: state.hasError, more: !state.isExhausted)
        }
    }

    private func select(added: Bool) {
        stopReading()
        self.added = added
        guard visible else { return }
        screen.show(["access": "available", "tab": added ? "added" : "forYou", "loading": true, "failed": false, "more": false, "posts": []])
        let resolved = pages() |> mapToSignal { [engine, hidden] page -> Signal<(Page, [Post]), NoError> in
            let ids = page.entries.flatMap(\.messageIds)
            guard !ids.isEmpty else { return .single((page, [])) }
            let messages = newsFeedMessages(engine: engine, ids: ids)
            let settings = engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ContentSettings())
            return combineLatest(messages, hidden, settings) |> map { messages, hidden, settings in
                (page, Post.resolve(page.entries, in: messages, hidden: hidden, settings: settings))
            }
        }
        content.set((resolved |> deliverOnMainQueue).start(next: { [weak self] page, posts in
            guard let self, self.available, self.added == added else { return }
            self.shown = Dictionary(uniqueKeysWithValues: posts.map { ($0.key, $0.target) })
            let rows = posts.map { post -> Value in
                ["key": .string(post.key), "avatar": .string(self.avatars.name(post.channel)), "name": .string(self.labels.title(post.channel)),
                 "date": .int(Int(post.date)), "preview": .string(self.labels.preview(post.body))]
            }
            self.screen.show(["posts": .list(rows), "loading": .bool(page.loading), "failed": .bool(page.failed), "more": .bool(page.more),
                              "now": .int(Int(Date().timeIntervalSince1970))])
        }))
    }
}
