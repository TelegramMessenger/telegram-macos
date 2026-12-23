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

    deinit { loading.dispose() }

    var messages: [Message] { page?.messages.filter { query.accepts(author: $0.author?.id) } ?? [] }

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
