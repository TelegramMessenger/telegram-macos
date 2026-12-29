import FeatureNavigation
import ChatHistoryModel
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PeerMediaPaging
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

final class SavedMessagesHistory {
    static func voteRestriction(poll: TelegramMediaPoll, chatPeer: EngineRawPeer?) -> Value {
        return .record([
            "countries": .list(poll.countries.map { .string($0) }),
            "restrictToSubscribers": .bool(poll.restrictToSubscribers),
            "channelName": .string(chatPeer?.displayTitle ?? ""),
        ])
    }

    private let searchRequest = MetaDisposable()
    private let searchMore = ValuePipe<Void>()
    private var peerWallpaper: TelegramWallpaper?
    private var appliedWallpaper: TableBackgroundMode?
    private(set) var query = ""
    private(set) var searchResult: SearchMessagesResultState?
    private var searchedPolls: [EngineMessage.Id: TelegramMediaPoll] = [:]

    func subscribe(_ driver: PeerMediaChatRowsDriver, disposables: DisposableSet) {
        let context = driver.context, peerId = driver.peerId
        disposables.add(context.engine.stickers.refreshSavedMessageTags(subPeerId: peerId).startStrict())
        let wallpaper = context.engine.data.subscribe(EngineItem.Peer.Wallpaper(id: peerId)) |> distinctUntilChanged
        let presentation = combineLatest(appearanceSignal, wallpaper, accountChatThemes(for: context), driver.profileTheme) |> deliverOnMainQueue
        disposables.add(presentation.start(next: { [weak self, weak driver] appearance, wallpaper, chatThemes, profile in
            guard let self, let driver else { return }
            var theme = appearance.presentation.withUpdatedEmoticonThemes(chatThemes)
            if let wallpaper { theme = theme.withUpdatedWallpaper(.init(wallpaper: .init(wallpaper), associated: nil)) }
            self.peerWallpaper = wallpaper
            driver.appearance = sharedMediaAppearance(.init(language: appearance.language, presentation: theme), isEmbeddedInProfile: driver.isEmbeddedInProfile, profileTheme: profile)
            self.updateWallpaper(driver)
            driver.publish()
        }))
    }

    var matches: [EngineRawMessageHistoryEntry]? {
        guard !query.isEmpty else { return nil }
        return (searchResult?.messages ?? []).map { message in
            let updated = searchedPolls[message.id].map { message.withUpdatedMedia([$0]) } ?? message
            return EngineRawMessageHistoryEntry(message: updated, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
        }
    }

    func voted(_ id: EngineMessage.Id, _ poll: TelegramMediaPoll) {
        if searchResult?.messages.contains(where: { $0.id == id }) == true { searchedPolls[id] = poll }
    }

    func loadMore() -> Bool {
        guard !query.isEmpty else { return false }
        searchMore.putNext(())
        return true
    }

    deinit {
        searchRequest.dispose()
    }

    private func updateWallpaper(_ driver: PeerMediaChatRowsDriver) {
        guard !driver.isEmbeddedInProfile, let view = driver.historyView else { return }
        guard peerWallpaper != nil else {
            if appliedWallpaper != nil, let screen = LoomScreenController.owner(of: view) {
                var theme = view.theme
                theme.wallpaper = screen.environment.context.theme.wallpaper
                theme.wallpaperProvider = screen.environment.context.theme.wallpaperProvider
                view.theme = theme
            }
            appliedWallpaper = nil
            return
        }
        let background = driver.appearance.presentation.backgroundMode
        guard appliedWallpaper != background || view.theme.wallpaperProvider != nil else { return }
        var theme = view.theme
        theme.wallpaper = LoomWallpaperMode(background)
        theme.wallpaperPhase = LoomScreenController.owner(of: view)?.environment.context.theme.wallpaperProvider?().phase ?? theme.wallpaperPhase
        theme.wallpaperProvider = nil
        appliedWallpaper = background
        view.theme = theme
    }

    func search(_ query: String, in driver: PeerMediaChatRowsDriver) {
        guard query != self.query else { return }
        searchRequest.set(nil)
        self.query = query
        searchResult = nil
        searchedPolls.removeAll()
        driver.resetToLatest()
        driver.publish()
        guard !query.isEmpty else { return }
        let location: SearchMessagesLocation = .peer(peerId: driver.context.peerId, fromId: nil, tags: nil, reactions: nil, threadId: driver.peerId.toInt64(), minDate: nil, maxDate: nil)
        let messages = driver.context.engine.messages
        let results = peerMediaSearchMessages(loadMore: searchMore.signal()) {
            messages.searchMessages(location: location, query: query, state: $0) |> delay(0.2, queue: .concurrentBackgroundQueue())
        }
        searchRequest.set((results |> deliverOnMainQueue).start(next: { [weak self, weak driver] result in
            guard let self, let driver, let result, self.query == query else { return }
            self.searchResult = .init(query, result)
            driver.publish()
        }))
    }
}
