import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientSearchCursor {
    case server(SearchMessagesState)
    case sample(Int)
}

struct ClientSearchPage {
    var messages: [Message]
    var readStates: [PeerId: CombinedPeerReadState] = [:]
    var next: ClientSearchCursor?
    var total = 0
}

final class ClientSearchFeed {
    typealias Load = (ClientSearchQuery, ClientSearchCursor?) -> Signal<ClientSearchPage, NoError>

    var changed: () -> Void = {}
    private(set) var isSearching = false
    private var isPaging = false
    private let load: Load
    private let loading = MetaDisposable()
    private var query = ClientSearchQuery()
    private var page: ClientSearchPage?

    init(load: @escaping Load) { self.load = load }

    convenience init(_ account: Account, engine: TelegramEngine, sample: Bool) {
        self.init { query, cursor in
            if sample { return ClientSample.search(account.postbox, query, after: cursor) }
            var state: SearchMessagesState?
            if case let .server(shown)? = cursor { state = shown }
            if let hashtag = query.hashtag, query.tab == .publicPosts {
                return engine.messages.searchHashtagPosts(hashtag: hashtag, state: state, limit: 40) |> map { ClientSearchPage(messages: $0.messages, readStates: $0.readStates, next: $0.completed ? nil : .server($1)) }
            }
            return engine.messages.searchMessages(location: query.location, query: query.text, state: state, limit: 40) |> map { ClientSearchPage(messages: $0.messages, readStates: $0.readStates, next: $0.completed ? nil : .server($1), total: Int($0.totalCount)) }
        }
    }

    deinit { loading.dispose() }

    var total: Int { page?.total ?? 0 }

    var messages: [Message] { page?.messages ?? [] }

    var canContinue: Bool { !isSearching && !isPaging && page?.next != nil }

    func isRead(_ message: Message) -> Bool { page?.readStates[message.id.peerId]?.isOutgoingMessageIndexRead(message.index) ?? true }

    func search(_ query: ClientSearchQuery, typed: Bool) {
        self.query = query
        if !typed { page = nil }
        (isSearching, isPaging) = (true, false)
        receive(typed ? load(query, nil) |> delay(0.3, queue: .mainQueue()) : load(query, nil))
    }

    func more() {
        guard canContinue, let next = page?.next else { return }
        isPaging = true
        receive(load(query, next))
    }

    func stop() {
        loading.set(nil)
        (page, isSearching, isPaging) = (nil, false, false)
    }

    private func receive(_ pages: Signal<ClientSearchPage, NoError>) {
        loading.set((pages |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self else { return }
            let stuck = self.isPaging && page.messages.count <= self.page?.messages.count ?? 0
            self.page = page
            if stuck { self.page?.next = nil }
            (self.isSearching, self.isPaging) = (false, false)
            self.changed()
        }))
    }
}
