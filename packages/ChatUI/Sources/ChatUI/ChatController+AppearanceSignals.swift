import TelegramCore
import SwiftSignalKit
import ThemeSettings
import ChatHistoryModel
import TelegramContext
import TelegramMedia
import TelegramTheme

extension TelegramEngine {
    func cacheMissingChatWallpaper(_ wallpaper: Wallpaper?, for theme: TelegramPresentationTheme) -> Signal<Wallpaper, NoError>? {
        guard let wallpaper, !backgroundExists(wallpaper, palette: theme.colors) else { return nil }
        return moveWallpaperToCache(engine: self, wallpaper: wallpaper)
    }
}

extension ChatTheme {
    func giftPresentation(for appearance: TelegramPresentationTheme) -> TelegramPresentationTheme? {
        guard case let .gift(gift, settings) = self, let unique = gift.unique,
              let setting = settings.first(where: { $0.baseTheme.palette.isDark == appearance.colors.isDark }),
              let wallpaper = setting.wallpaper else { return nil }
        return appearance.withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper.uiWallpaper(unique), associated: nil)).withUpdatedColors(setting.palette)
    }
}

struct ChatCustomization: Equatable {
    var theme: ChatTheme?
    var wallpaper: TelegramWallpaper?

    init(_ data: EngineCachedPeerData? = nil) {
        switch data {
        case let data as CachedUserData: (theme, wallpaper) = (data.chatTheme, data.wallpaper)
        case let data as CachedChannelData: (theme, wallpaper) = (data.chatTheme, data.wallpaper)
        case let data as CachedGroupData: theme = data.chatTheme
        default: break
        }
    }
}

struct ChatAppearance {
    var customization = ChatCustomization()
    var uploading: TelegramWallpaper?
    var app: Appearance
    var themes: [(ChatTheme, TelegramPresentationTheme)] = []
    var preview: (ChatTheme?, TelegramPresentationTheme)?
    var isPlain = false
    var isAssistant = false

    var base: TelegramPresentationTheme { app.presentation }
    var emoticon: ChatTheme? { preview.map(\.0) ?? customization.theme }

    var wallpaper: Wallpaper? {
        if let wallpaper = uploading ?? customization.wallpaper { return wallpaper.uiWallpaper() }
        guard case let .gift(gift, settings)? = customization.theme, let unique = gift.unique else { return nil }
        return settings.first { $0.baseTheme.palette.isDark == base.colors.isDark }?.wallpaper?.uiWallpaper(unique)
    }

    private var theme: TelegramPresentationTheme {
        if let preview { return preview.1 }
        guard let theme = customization.theme else { return base }
        if case .gift = theme { return theme.giftPresentation(for: base) ?? base }
        return themes.first { $0.0 == theme }?.1 ?? base
    }

    func presentation(after previous: TelegramPresentationTheme) -> TelegramPresentationTheme {
        var result = theme.withUpdatedEmoticonThemes(themes)
        if isPlain {
            result = result.withUpdatedChatMode(false).withUpdatedWallpaper(ThemeWallpaper(wallpaper: .none, associated: nil))
        } else if preview == nil, let wallpaper = wallpaper.map({ ThemeWallpaper(wallpaper: $0, associated: nil) }), wallpaper != result.wallpaper {
            result = result.withUpdatedWallpaper(wallpaper, retainingBackgroundFrom: previous)
        }
        return isAssistant ? result.assistantChatPresentation() : result
    }
}

extension ChatController {
    func followAppearance(plainContent: Bool) {
        let context = self.context, peerId = chatInteraction.peerId
        let isAssistant = chatInteraction.assistantLayout
        let customization = chatInteraction.hiddenChatsFloor != nil ? .single(ChatCustomization())
            : peerView.get() |> map { ChatCustomization($0.cachedData) } |> distinctUntilChanged
        let uploading = .single([:]) |> then(context.account.pendingPeerMediaUploadManager.uploadingPeerMedia) |> map { media -> TelegramWallpaper? in
            guard case let .wallpaper(wallpaper, _)? = media[peerId]?.content else { return nil }
            return wallpaper
        } |> distinctUntilChanged
        let appearance = combineLatest(queue: queue, customization, uploading, appearanceSignal, accountChatThemes(for: context), chatThemeTempValue.get())
        |> mapToSignal { customization, uploading, app, themes, preview -> Signal<(ChatAppearance, isCached: Bool), NoError> in
            let appearance = ChatAppearance(customization: customization, uploading: uploading, app: app, themes: themes, preview: preview, isPlain: plainContent, isAssistant: isAssistant)
            guard let load = context.engine.cacheMissingChatWallpaper(appearance.wallpaper, for: appearance.base) else { return .single((appearance, true)) }
            return .single((appearance, false)) |> then(load |> map { _ in (appearance, true) })
        }
        mutateState { $0.awaited.insert(\ChatControllerState.history.presentation) }
        show(appearance) { chat, update in
            chat.mutateState { state in
                (state.emoticon, state.appearance) = (update.0.emoticon, update.0.app)
                if update.isCached { state.presentation = update.0.presentation(after: state.presentation) }
                state.awaited.remove(\ChatControllerState.history.presentation)
            }
            chat.chatThemeValue.set(.single((chat.uiState.emoticon, chat.uiState.presentation)))
        }
    }

    func followTranslation() {
        let context = self.context, peerId = chatLocation.peerId, threadId = chatLocation.threadId
        guard peerId.namespace != Namespaces.Peer.SecretChat, peerId != context.peerId, mode != .pinned, mode != .scheduled else { return }
        let translate = ChatLiveTranslateContext(
            peerId: peerId, context: context, visit: mode == .history && context.isPremium ? newsRecommendationVisit?.translation : nil,
            visibleHistory: chatInteraction.hiddenChatsFloor.map { hiddenChatsVisibleHistory(context: context, peerId: peerId, threadId: threadId, floor: $0) }
        )
        liveTranslate = translate
        follow(\.header.translate, translate.state |> map(Optional.init))
        show(translate.summarizeCompleted) { chat, messageId in
            chat.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .top(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: chat.genericView.panelsHeight))
        }
    }

    func followPeerStatus() {
        let context = self.context, peerId = chatInteraction.peerId
        let status = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PeerSettings(id: peerId))
        follow(\.history.peerStatus, status |> deliverOnMainQueue |> beforeNext { [weak self] status in
            guard let self, status?.phoneCountry != nil, self.groupsInCommon == nil else { return }
            let groups = GroupsInCommonContext(account: context.account, peerId: peerId)
            self.groupsInCommon = groups
            self.follow(\.history.commonGroups, awaited: false, groups.state |> map(Optional.init))
        })
        guard peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudChannel, peerId != context.peerId, mode == .history else { return }
        let stories = PeerExpiringStoryListContext(account: context.account, peerId: peerId)
        self.stories = stories
        follow(\.header.stories, awaited: false, stories.state |> map(Optional.init))
    }
}
