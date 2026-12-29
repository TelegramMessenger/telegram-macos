import FeatureNavigation
import AppAnalytics
import ChatHistoryModel
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PeerMediaPaging
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

final class SavedMessagesHistory {
    static func voteRestriction(poll: TelegramMediaPoll, chatPeer: Peer?) -> Value {
        return .record([
            "countries": .list(poll.countries.map { .string($0) }),
            "restrictToSubscribers": .bool(poll.restrictToSubscribers),
            "channelName": .string(chatPeer?.displayTitle ?? ""),
        ])
    }

    let driver: PeerMediaChatRowsDriver
    private let searchRequest = MetaDisposable()
    private let searchMore = ValuePipe<Void>()
    private var peerWallpaper: TelegramWallpaper?
    private var appliedWallpaper: TableBackgroundMode?
    private var query = ""
    private var searchResult: SearchMessagesResultState?
    private var searchedPolls: [EngineMessage.Id: TelegramMediaPoll] = [:]

    init<Context: AccountContextProtocol>(
        context: Context,
        peerId: EnginePeer.Id,
        isEmbeddedInProfile: Bool,
        profileTheme: Signal<ProfileColors?, NoError>,
        analyticsContext: AnalyticsContext?
    ) {
        self.driver = PeerMediaChatRowsDriver(
            context: context,
            peerId: peerId,
            isEmbeddedInProfile: isEmbeddedInProfile,
            profileTheme: profileTheme,
            analyticsContext: analyticsContext,
            config: .init(
                chatLocation: ChatLocation.makeSaved(context.peerId, peerId: peerId),
                mode: .thread(mode: .saved(origin: .init(peerId: peerId, namespace: 0, id: 0))),
                isSavedMessages: true,
                tag: nil,
                scrollTopEvent: "savedScrollTop",
                voteEvent: "savedVote",
                closeEvent: "savedClosePoll",
                revealEvent: "savedRevealMedia",
                voteFailedEvent: "savedVoteFailed"
            )
        )
        driver.pageSearch = { [weak self] in
            guard let self, !self.query.isEmpty else { return false }
            self.searchMore.putNext(())
            return true
        }
        driver.onVoted = { [weak self] id, poll in
            guard self?.searchResult?.messages.contains(where: { $0.id == id }) == true else { return }
            self?.searchedPolls[id] = poll
        }
        driver.subscribeExtra = { [weak self] disposables in
            guard let self else { return }
            disposables.add(context.engine.stickers.refreshSavedMessageTags(subPeerId: peerId).startStrict())
            let wallpaper = context.engine.data.subscribe(EngineItem.Peer.Wallpaper(id: peerId)) |> distinctUntilChanged
            let presentation = combineLatest(appearanceSignal, wallpaper, accountChatThemes(for: context), profileTheme) |> deliverOnMainQueue
            disposables.add(presentation.start(next: { [weak self] appearance, wallpaper, chatThemes, profile in
                guard let self else { return }
                var theme = appearance.presentation.withUpdatedEmoticonThemes(chatThemes)
                if let wallpaper { theme = theme.withUpdatedWallpaper(.init(wallpaper: .init(wallpaper), associated: nil)) }
                self.peerWallpaper = wallpaper
                self.driver.appearance = sharedMediaAppearance(.init(language: appearance.language, presentation: theme), isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: profile)
                self.updateWallpaper()
                self.driver.publish()
            }))
        }
        driver.buildPayload = { [weak self] presentation in
            guard let self else { return ([], { _ in .null }) }
            let found = (self.searchResult?.messages ?? []).map { message in
                let updated = self.searchedPolls[message.id].map { message.withUpdatedMedia([$0]) } ?? message
                return MessageHistoryEntry(message: updated, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
            }
            let messages = self.query.isEmpty ? self.driver.page?.history.entries ?? [] : found
            let chatEntries: [ChatHistoryEntry] = messageEntries(
                messages,
                renderType: presentation.bubbled ? .bubble : .list,
                pollAnswersLoading: self.driver.answers,
                groupingPhotos: true,
                searchState: self.searchResult,
                chatTheme: presentation,
                mediaRevealed: self.driver.revealed,
                automaticDownload: self.driver.page?.initialData.autodownloadSettings ?? .defaultSettings,
                accountPeerId: context.peerId,
                contentConfig: context.contentConfig
            ).reversed()
            return (chatEntries, { [query = self.query, hasHistory = self.driver.page != nil, searched = self.searchResult != nil] ids in
                .record(["ready": true, "query": .string(query), "hasHistory": .bool(hasHistory), "hasSearchResult": .bool(searched),
                         "isEmbeddedInProfile": .bool(isEmbeddedInProfile), "bubbled": .bool(presentation.bubbled), "rows": .list(ids)])
            })
        }
    }

    deinit {
        searchRequest.dispose()
    }

    private func updateWallpaper() {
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

    func search(_ query: String) {
        guard query != self.query else { return }
        searchRequest.set(nil)
        self.query = query
        searchResult = nil
        searchedPolls.removeAll()
        driver.resetToLatest()
        driver.publish()
        if let view = driver.historyView, let scroll = view.firstScroll() {
            view.scroll(scroll, toOffset: 0, animated: false)
        }
        guard !query.isEmpty else { return }
        let location: SearchMessagesLocation = .peer(peerId: driver.context.peerId, fromId: nil, tags: nil, reactions: nil, threadId: driver.peerId.toInt64(), minDate: nil, maxDate: nil)
        let messages = driver.context.engine.messages
        let results = peerMediaSearchMessages(loadMore: searchMore.signal()) {
            messages.searchMessages(location: location, query: query, state: $0) |> delay(0.2, queue: .concurrentBackgroundQueue())
        }
        searchRequest.set((results |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, let result, self.query == query else { return }
            self.searchResult = .init(query, result)
            self.driver.publish()
        }))
    }
}
