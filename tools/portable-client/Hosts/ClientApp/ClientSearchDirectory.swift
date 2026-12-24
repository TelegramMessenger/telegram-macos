import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSearchDirectory {
    typealias Entry = (peer: Peer, subscribers: Int32?)

    struct Lists {
        var own: [Entry] = []
        var suggested: [Entry] = []
    }

    private let account: Account
    private let engine: TelegramEngine
    private let sample: Bool

    init(_ account: Account, engine: TelegramEngine, sample: Bool) { (self.account, self.engine, self.sample) = (account, engine, sample) }

    var downloads: Signal<[Message], NoError> {
        recentDownloadItems(postbox: account.postbox) |> map { items in
            var seen = Set<MessageId>()
            return items.map(\.message).filter { seen.insert($0.id).inserted }
        }
    }

    var postSearches: Signal<TelegramGlobalPostSearchState?, NoError> {
        sample ? .single(ClientSample.postSearches) : engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.GlobalPostSearchState())
    }

    func countPostSearches() -> Disposable { sample ? EmptyDisposable : engine.messages.refreshGlobalPostSearchState().start() }

    func lists(_ tab: ClientSearchTab) -> Signal<Lists, NoError> { tab == .apps ? apps() : channels() }

    func refresh(_ tab: ClientSearchTab) -> Disposable {
        if sample { return EmptyDisposable }
        guard tab == .apps else { return engine.peers.requestGlobalRecommendedChannelsIfNeeded().start() }
        let requests = DisposableSet()
        requests.add(engine.peers.requestRecommendedAppsIfNeeded().start())
        requests.add(engine.peers.managedUpdatedRecentApps().start())
        return requests
    }

    private func channels() -> Signal<Lists, NoError> {
        let postbox = account.postbox
        let joined = engine.messages.getAllLocalChannels(count: 100) |> mapToSignal { ids in
            postbox.transaction { transaction in
                ids.compactMap { id -> Entry? in transaction.getPeer(id).map { ($0, (transaction.getPeerCachedData(peerId: id) as? CachedChannelData)?.participantsSummary.memberCount) } }
            }
        }
        let suggested: Signal<[Entry], NoError> = sample ? .single(ClientSample.suggestedChannels) : engine.peers.recommendedChannels(peerId: nil) |> map { ($0?.channels ?? []).map { ($0.peer._asPeer(), $0.subscribers) } }
        return combineLatest(joined, suggested) |> map { Lists(own: $0.filter { ClientSearchTab.channels.lists($0.peer) }, suggested: $1) }
    }

    private func apps() -> Signal<Lists, NoError> {
        if sample { return .single(ClientSample.appLists) }
        let postbox = account.postbox
        func entries(_ ids: [PeerId]) -> Signal<[Entry], NoError> {
            postbox.transaction { transaction in ids.compactMap { transaction.getPeer($0) as? TelegramUser }.map { ($0, $0.subscriberCount) } }
        }
        return combineLatest(engine.peers.recentApps() |> mapToSignal(entries), engine.peers.recommendedAppPeerIds() |> mapToSignal { entries($0 ?? []) }) |> map { Lists(own: $0, suggested: $1) }
    }
}
