import TelegramCore
import Postbox
import SwiftSignalKit
import ThemeSettings
import ChatHistoryModel
import TelegramContext
import TelegramMedia
import TelegramTheme

extension TelegramEngine {
    func cacheMissingChatWallpaper(_ wallpaper: Wallpaper?, for theme: TelegramPresentationTheme) -> Signal<Wallpaper, NoError>? {
        guard let wallpaper, !backgroundExists(wallpaper, palette: theme.colors) else { return nil }
        return moveWallpaperToCache(postbox: account.postbox, wallpaper: wallpaper)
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

struct ChatControllerAppearanceSignals {
    let recommendedChannels: Signal<RecommendedChannels?, NoError>
    let counters: Signal<ChatTitleCounters, NoError>
    let monoforumTopics: Promise<[EngineChatList.Item]?>
}

extension ChatController {
    func startAppearanceSignals(chatLocation: @escaping () -> ChatLocation, plainContent: Bool) -> ChatControllerAppearanceSignals {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let mode = self.mode
        let peerId: PeerId = self.chatInteraction.peerId
        let isThread = chatInteraction.mode.isThreadMode
        let customChatContents = chatInteraction.mode.customChatContents
        let hidesChatCustomization = self.chatInteraction.hiddenChatsFloor != nil
        let themeEmoticon: Signal<ChatTheme?, NoError> = self.peerView.get() |> map {
            hidesChatCustomization ? nil : $0.cachedData
        } |> map { cachedData in
            return (cachedData as? CachedUserData)?.chatTheme ?? (cachedData as? CachedGroupData)?.chatTheme ?? (cachedData as? CachedChannelData)?.chatTheme
        } |> distinctUntilChanged

        var uploadingPeerMedia = context.account.pendingPeerMediaUploadManager.uploadingPeerMedia
        uploadingPeerMedia = .single([:]) |> then(uploadingPeerMedia)

        let wallpaper: Signal<WallpaperTuple, NoError> = combineLatest(uploadingPeerMedia, self.peerView.get(), appearanceSignal) |> map { uploading, peerView, appearance in
            if case let .wallpaper(wallpaper, _)? = uploading[peerId]?.content {
                return WallpaperTuple(wallpaper.uiWallpaper(), appearance)
            }
            guard !hidesChatCustomization, let data = peerView.cachedData else {
                return WallpaperTuple(nil, appearance)
            }
            let user = data as? CachedUserData
            let channel = data as? CachedChannelData
            if let wallpaper = user?.wallpaper ?? channel?.wallpaper {
                return WallpaperTuple(wallpaper.uiWallpaper(), appearance)
            }
            guard case let .gift(gift, settings)? = user?.chatTheme ?? channel?.chatTheme, case let .unique(unique) = gift else {
                return WallpaperTuple(nil, appearance)
            }
            let setting = settings.first { $0.baseTheme.palette.isDark == appearance.presentation.colors.isDark }
            return WallpaperTuple(setting?.wallpaper?.uiWallpaper(unique), appearance)
        } |> distinctUntilChanged

        let chatTheme:Signal<(ChatTheme?, TelegramPresentationTheme), NoError> = combineLatest(accountChatThemes(for: context), themeEmoticon, appearanceSignal) |> map { chatThemes, chatTheme, appearance -> (ChatTheme?, TelegramPresentationTheme) in

            var theme: TelegramPresentationTheme = appearance.presentation
            if let chatTheme = chatTheme {
                switch chatTheme {
                case .emoticon:
                    let chatThemeData = chatThemes.first(where: { $0.0 == chatTheme})?.1
                    theme = chatThemeData ?? appearance.presentation
                case .gift:
                    theme = chatTheme.giftPresentation(for: theme) ?? theme
                }
            }
            if plainContent {
                theme = theme.withUpdatedChatMode(false).withUpdatedWallpaper(ThemeWallpaper(wallpaper: .none, associated: nil))
            }
            return (chatTheme, theme)
        }

        let themeWallpaper: Signal<WallpaperResult, NoError> = wallpaper |> mapToSignal { value in
            guard let load = context.engine.cacheMissingChatWallpaper(value.wallpaper, for: value.appearance.presentation) else {
                return .single(.result(value.wallpaper))
            }
            return .single(.loading) |> then(load |> map { .result($0) })
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue

        let effectiveTheme: Signal<ThemeTuple, NoError> = combineLatest(chatTheme, chatThemeTempValue.get()) |> map { base, temp in
            let shown = temp ?? base
            return .init(theme: shown.1, emoticon: shown.0, baseTheme: base.1, temp: temp != nil)
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue


        if chatLocation().peerId.namespace != Namespaces.Peer.SecretChat, chatLocation().peerId != context.peerId, mode != .pinned, mode != .scheduled {
            self.liveTranslate = .init(peerId: chatLocation().peerId, context: context, visit: mode == .history && context.isPremium ? self.newsRecommendationVisit?.translation : nil, visibleHistory: self.chatInteraction.hiddenChatsFloor.map { hiddenChatsVisibleHistory(context: context, peerId: chatLocation().peerId, threadId: chatLocation().threadId, floor: $0) })
        } else {
            self.liveTranslate = nil
        }

        let translateSignal: Signal<ChatLiveTranslateContext.State?, NoError>
        if let liveTranslate = self.liveTranslate {
            translateSignal = liveTranslate.state
            |> map(Optional.init)

            presentationDisposable.add((liveTranslate.summarizeCompleted |> deliverOnMainQueue).start(next: { [weak self] messageId in
                self?.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .top(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: self?.genericView.headerState.height ?? 10))
            }))
        } else {
            translateSignal = .single(nil)
        }

        if chatLocation().peerId.namespace == Namespaces.Peer.CloudUser || chatLocation().peerId.namespace == Namespaces.Peer.CloudChannel, chatLocation().peerId != context.peerId, mode == .history {
            self.stories = PeerExpiringStoryListContext(account: context.account, peerId: peerId)
        } else {
            self.stories = nil
        }

        let storiesSignal: Signal<PeerExpiringStoryListContext.State?, NoError>
        if let stories = self.stories {
            storiesSignal = .single(nil) |> then(stories.state |> map(Optional.init))
        } else {
            storiesSignal = .single(nil)
        }

        let recommendedChannels: Signal<RecommendedChannels?, NoError>
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            recommendedChannels = context.engine.peers.recommendedChannels(peerId: peerId)
        } else {
            recommendedChannels = .single(nil)
        }

        let onlineCounterMode: Signal<Int, NoError> = peerView.get() |> map { peerView -> Int in
            guard let peer = peerViewMainPeer(peerView), peer.isSupergroup || peer.isGigagroup, let cachedData = peerView.cachedData as? CachedChannelData else {
                return 0
            }
            return (cachedData.participantsSummary.memberCount ?? 0) > 200 ? 2 : 1
        } |> distinctUntilChanged

        let counters: Signal<ChatTitleCounters, NoError> = combineLatest(onlineCounterMode, self.chatLocationValue) |> mapToSignal { onlineCounterMode, chatLocation in
            let threadId = chatLocation.threadId

            let answersCount: Signal<Int32?, NoError>
            let onlineMemberCount:Signal<Int32?, NoError>

            if let threadId, case let .thread(data) = chatLocation {
                let isSavedChat = mode.isSavedMessagesThread || (mode == .preview && data.peerId == context.peerId)
                typealias Count = TelegramEngine.EngineData.Item.Messages.MessageCount
                if isSavedChat || data.isMonoforumPost {
                    answersCount = context.engine.data.subscribe(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId(data.threadId)),
                        Count(peerId: peerId, threadId: data.threadId, tag: [])
                    ) |> map { _, count in isSavedChat ? count.map(Int32.init) : Int32(count ?? 0) }
                } else if isThread {
                    answersCount = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: data.effectiveTopId))
                        |> map { $0?._asMessage().attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first?.count }
                        |> deliverOnMainQueue
                } else {
                    answersCount = context.engine.data.subscribe(
                        Count(peerId: peerId, threadId: threadId, tag: []),
                        Count(peerId: peerId, threadId: threadId, tag: [], namespace: Namespaces.Message.Local)
                    ) |> map { cloud, local -> Int32? in
                        let replies = max(0, (cloud ?? 0) - (threadId == 1 ? 0 : 1))
                        return Int32(replies + (local ?? 0))
                    } |> deliverOnMainQueue
                }
            } else {
                answersCount = .single(nil)
            }

            switch onlineCounterMode {
            case 2:
                onlineMemberCount = context.peerChannelMemberCategoriesContextsManager.recentOnline(peerId: peerId)  |> map(Optional.init) |> deliverOnMainQueue
            case 1:
                onlineMemberCount = context.peerChannelMemberCategoriesContextsManager.recentOnlineSmall(peerId: peerId)  |> map(Optional.init) |> deliverOnMainQueue
            default:
                onlineMemberCount = .single(nil)
            }

            return combineLatest(answersCount, onlineMemberCount) |> map {
                return .init(replies: $0, online: $1)
            }
        } |> deliverOnMainQueue

        let groupsInCommon = GroupsInCommonContext(account: context.account, peerId: peerId)
        self.groupsInCommon = groupsInCommon

        let monoforumTopics: Promise<[EngineChatList.Item]?> = Promise()

        presentationDisposable.add(combineLatest(queue:.mainQueue(), effectiveTheme, themeWallpaper, translateSignal, storiesSignal, accountChatThemes(for: context), context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PeerSettings(id: peerId)), Signal<GroupsInCommonState?, NoError>.single(nil) |> then(groupsInCommon.state |> map(Optional.init))).start(next: { [weak self] presentation, wallpaper, translate, storyState, emoticonThemes, peerStatus, groupsInCommon in
            let emoticon = presentation.emoticon
            let theme = presentation.theme
            self?.mutateState { current in
                current.presentation_emoticon = emoticon
                current.presentationResolved = true
                current.translate = translate
                current.storyState = storyState
                current.peerStatus = peerStatus
                current.commonGroups = groupsInCommon
                switch wallpaper {
                case let .result(result):
                    current.presentation = self?.cachedPresentation(theme, withEmoticonThemes: emoticonThemes) ?? theme.withUpdatedEmoticonThemes(emoticonThemes)
                    if let wallpaper = result, !presentation.temp {
                        current.bespoke_wallpaper = .init(wallpaper: wallpaper, associated: nil)
                    } else {
                        current.bespoke_wallpaper = current.presentation.wallpaper
                    }
                    if current.presentation.wallpaper != current.bespoke_wallpaper {
                        let wallpaper = current.bespoke_wallpaper ?? theme.wallpaper
                        current.presentation = self?.cachedPresentation(current.presentation, withWallpaper: wallpaper)
                            ?? current.presentation.withUpdatedWallpaper(wallpaper)
                    }
                case .loading:
                    break
                }
                if plainContent {
                    current.presentation = current.presentation.withUpdatedChatMode(false).withUpdatedWallpaper(ThemeWallpaper(wallpaper: .none, associated: nil))
                }
                if customChatContents?.kind.isAIAssistant == true {
                    current.presentation = self?.assistantPresentation(current.presentation) ?? current.presentation
                }
            }

            let presentation = self?.uiState.with { ($0.presentation_emoticon, $0.presentation )}
            if let presentation {
                self?.chatThemeValue.set(.single(presentation))
            }
            self?.readyInput("appearance")
            if let state = translate {
                self?.chatInteraction.update({ current in
                    return current.withUpdatedTranslateState(.init(state))
                })
                self?.genericView.history.notifyScrollHandlers()
            }
        }))
        return ChatControllerAppearanceSignals(recommendedChannels: recommendedChannels, counters: counters, monoforumTopics: monoforumTopics)
    }
}
