import AppAnalytics
import ChatHistoryModel
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramCore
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
    private var peerWallpaper: TelegramWallpaper?
    private var appliedWallpaper: TableBackgroundMode?
    private var query = ""
    private var searchResult: SearchMessagesResultState?
    private var searchedPolls: [MessageId: TelegramMediaPoll] = [:]

    init<Context: AccountContextProtocol>(
        context: Context,
        peerId: PeerId,
        isEmbeddedInProfile: Bool,
        profileTheme: Signal<PeerMediaProfileColors?, NoError>,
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
        driver.canPage = { [weak self] in self?.query.isEmpty == true }
        driver.onVoted = { [weak self] id, poll in
            if self?.searchResult?.messages.contains(where: { $0.id == id }) == true {
                self?.searchedPolls[id] = poll
            }
        }
        driver.subscribeExtra = { [weak self] disposables in
            guard let self, let data = self.driver.data else { return }
            disposables.add(data.refreshTags.startStrict())
            let wallpaper = data.wallpaper |> distinctUntilChanged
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
            let messages: [MessageHistoryEntry]
            let search: SearchMessagesResultState?
            if self.query.isEmpty {
                messages = self.driver.page?.history.entries ?? []
                search = nil
            } else {
                messages = self.searchResult?.messages.map { message in
                    let updated = self.searchedPolls[message.id].map { message.withUpdatedMedia([$0]) } ?? message
                    return MessageHistoryEntry(message: updated, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
                } ?? []
                search = self.searchResult
            }
            let chatEntries: [ChatHistoryEntry] = messageEntries(
                messages,
                renderType: presentation.bubbled ? .bubble : .list,
                pollAnswersLoading: self.driver.answers,
                groupingPhotos: true,
                searchState: search,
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
        switch background {
        case let .color(color):
            theme.wallpaper = .color(color.cgColor)
        case let .gradient(colors, rotation):
            theme.wallpaper = .gradient(colors.map(\.cgColor), rotation: CGFloat(rotation ?? 0))
        case let .background(image, intensity, colors, rotation):
            theme.wallpaper = image.cgImage(forProposedRect: nil, context: nil, hints: nil).map {
                .pattern($0, size: image.size, colors: (colors ?? []).map(\.cgColor), intensity: CGFloat(intensity ?? 50), rotation: CGFloat(rotation ?? 0))
            }
        case .plain, .tiled:
            theme.wallpaper = nil
        }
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
        guard !query.isEmpty, let data = driver.data else { return }
        let signal = data.search(query)
            |> delay(0.2, queue: .concurrentBackgroundQueue())
            |> deliverOnMainQueue
        searchRequest.set(signal.start(next: { [weak self] result in
            guard let self, self.query == query else { return }
            self.searchResult = .init(query, result)
            self.driver.publish()
        }))
    }
}
