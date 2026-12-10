import TelegramCore
import Postbox
import SwiftSignalKit
import ThemeSettings
import ChatHistoryModel
import TelegramContext
import TelegramMediaUtils
import TelegramTheme

struct ChatControllerAppearanceSignals {
    let appearanceReady: ValuePromise<Bool>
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
            hidesChatCustomization ? nil : ($0 as? PeerView)?.cachedData
        } |> map { cachedData in
            var chatTheme: ChatTheme? = nil
            if let cachedData = cachedData as? CachedUserData {
                chatTheme = cachedData.chatTheme
            } else if let cachedData = cachedData as? CachedGroupData {
                chatTheme = cachedData.chatTheme
            } else if let cachedData = cachedData as? CachedChannelData {
                chatTheme = cachedData.chatTheme
            }
            return chatTheme
        } |> distinctUntilChanged

        var uploadingPeerMedia = context.account.pendingPeerMediaUploadManager.uploadingPeerMedia
        uploadingPeerMedia = .single([:]) |> then(uploadingPeerMedia)

        let wallpaper: Signal<WallpaperTuple, NoError> = combineLatest(uploadingPeerMedia, self.peerView.get(), appearanceSignal) |> map { uploading, peerView, appearance in
            if let content = uploading[peerId]?.content {
                switch content {
                case let .wallpaper(wallpaper, _):
                    return WallpaperTuple(wallpaper.uiWallpaper(), appearance)
                }
            }
            if let peerView = peerView as? PeerView, !hidesChatCustomization {

                var wallpaper: TelegramWallpaper?
                var chatTheme: ChatTheme?

                if let data = peerView.cachedData as? CachedUserData {
                    wallpaper = data.wallpaper
                    chatTheme = data.chatTheme
                } else if let data = peerView.cachedData as? CachedChannelData {
                    wallpaper = data.wallpaper
                    chatTheme = data.chatTheme
                }
                if let wallpaper {
                    return WallpaperTuple(wallpaper.uiWallpaper(), appearance)
                } else if let chatTheme {
                    switch chatTheme {
                    case let .gift(gift, settings):
                        let setting = settings.first(where: { $0.baseTheme.palette.isDark == appearance.presentation.colors.isDark })
                        switch gift {
                        case let .unique(unique):
                            return WallpaperTuple(setting?.wallpaper?.uiWallpaper(unique), appearance)
                        default:
                            break
                        }
                    default:
                        break
                    }
                }
            }
            return WallpaperTuple(nil, appearance)
        } |> distinctUntilChanged

        let chatTheme:Signal<(ChatTheme?, TelegramPresentationTheme), NoError> = combineLatest(accountChatThemes(for: context), themeEmoticon, appearanceSignal) |> map { chatThemes, chatTheme, appearance -> (ChatTheme?, TelegramPresentationTheme) in

            var theme: TelegramPresentationTheme = appearance.presentation
            if let chatTheme = chatTheme {
                switch chatTheme {
                case .emoticon:
                    let chatThemeData = chatThemes.first(where: { $0.0 == chatTheme})?.1
                    theme = chatThemeData ?? appearance.presentation
                case let .gift(gift, settings):
                    let setting = settings.first(where: { $0.baseTheme.palette.isDark == appearance.presentation.colors.isDark })
                    if let unique = gift.unique, let setting, let wallpaper = setting.wallpaper {
                        theme = theme.withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper.uiWallpaper(unique), associated: nil)).withUpdatedColors(setting.palette)
                    }
                }
            }
            if plainContent {
                theme = theme.withUpdatedChatMode(false).withUpdatedWallpaper(ThemeWallpaper(wallpaper: .none, associated: nil))
            }
            return (chatTheme, theme)
        }

        let themeWallpaper: Signal<WallpaperResult, NoError> = wallpaper |> mapToSignal { value in
            let wallpaper = value.wallpaper
            let appearance = value.appearance

            if let wallpaper = wallpaper {
                if backgroundExists(wallpaper, palette: appearance.presentation.colors) {
                    return .single(.result(wallpaper))
                } else {
                    return .single(.loading) |> then(moveWallpaperToCache(postbox: context.account.postbox, wallpaper: wallpaper) |> map {
                        .result($0)
                    })
                }
            }
            return .single(.result(nil))
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue

        let effectiveTheme: Signal<ThemeTuple, NoError> = combineLatest(chatTheme, chatThemeTempValue.get()) |> map { genuie, temp in
            if let temp = temp {
                return .init(theme: temp.1, emoticon: temp.0, genuie: genuie.1, temp: true)
            } else {
                return .init(theme: genuie.1, emoticon: genuie.0, genuie: genuie.1, temp: false)
            }
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue

        let appearanceReady: ValuePromise<Bool> = ValuePromise(ignoreRepeated: true)

        if chatLocation().peerId.namespace != Namespaces.Peer.SecretChat, chatLocation().peerId != context.peerId, mode != .pinned, mode != .scheduled {
            self.liveTranslate = .init(peerId: chatLocation().peerId, context: context, visibleHistory: self.chatInteraction.hiddenChatsFloor.map { hiddenChatsVisibleHistory(context: context, peerId: chatLocation().peerId, threadId: chatLocation().threadId, floor: $0) })
        } else {
            self.liveTranslate = nil
        }

        let translateSignal: Signal<ChatLiveTranslateContext.State?, NoError>
        if let liveTranslate = self.liveTranslate {
            translateSignal = liveTranslate.state
            |> map(Optional.init)

            liveTranslateDisposable.set((liveTranslate.summarizeCompleted |> deliverOnMainQueue).start(next: { [weak self] messageId in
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

        let onlineCounterMode: Signal<Int, NoError> = peerView.get() |> map { view -> Int in
            guard let peerView = view as? PeerView, let peer = peerViewMainPeer(peerView), peer.isSupergroup || peer.isGigagroup, let cachedData = peerView.cachedData as? CachedChannelData else {
                return 0
            }
            return (cachedData.participantsSummary.memberCount ?? 0) > 200 ? 2 : 1
        } |> distinctUntilChanged

        let counters: Signal<ChatTitleCounters, NoError> = combineLatest(onlineCounterMode, self.chatLocationValue) |> mapToSignal { onlineCounterMode, chatLocation in
            let threadId = chatLocation.threadId

            let answersCount: Signal<Int32?, NoError>
            let onlineMemberCount:Signal<Int32?, NoError>

            if let threadId {
                switch chatLocation {
                case let .thread(data):
                    let isSavedChat = mode.isSavedMessagesThread || (mode == .preview && data.peerId == context.peerId)
                    if isSavedChat || data.isMonoforumPost {
                        let savedMessagesPeerId: PeerId = PeerId(data.threadId)

                        let threadPeerId = savedMessagesPeerId
                        let basicPeerKey: PostboxViewKey = .basicPeer(threadPeerId)
                        let countViewKey: PostboxViewKey = .historyTagSummaryView(tag: MessageTags(), peerId: peerId, threadId: savedMessagesPeerId.toInt64(), namespace: Namespaces.Message.Cloud, customTag: nil)
                        answersCount = context.account.postbox.combinedView(keys: [basicPeerKey, countViewKey])
                        |> map { views -> Int32? in
                            let count = (views.views[countViewKey] as? MessageHistoryTagSummaryView)?.count
                            return isSavedChat ? count : count ?? 0
                        }

                    } else if isThread {
                        answersCount = context.account.postbox.messageView(data.effectiveTopId)
                            |> map {
                                $0.message?.attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first
                            }
                            |> map {
                                $0?.count
                            }
                            |> deliverOnMainQueue
                    } else {
                        let countViewKey: PostboxViewKey = .historyTagSummaryView(tag: MessageTags(), peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, customTag: nil)
                        let localCountViewKey: PostboxViewKey = .historyTagSummaryView(tag: MessageTags(), peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Local, customTag: nil)

                        answersCount = context.account.postbox.combinedView(keys: [countViewKey, localCountViewKey])
                        |> map { views -> Int32 in
                            var messageCount = 0
                            if let summaryView = views.views[countViewKey] as? MessageHistoryTagSummaryView, let count = summaryView.count {
                                if threadId == 1 {
                                    messageCount += Int(count)
                                } else {
                                    messageCount += max(Int(count) - 1, 0)
                                }
                            }
                            if let summaryView = views.views[localCountViewKey] as? MessageHistoryTagSummaryView, let count = summaryView.count {
                                messageCount += Int(count)
                            }
                            return Int32(messageCount)
                        } |> map(Optional.init) |> deliverOnMainQueue
                    }
                default:
                    answersCount = .single(nil)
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
            let genuie = presentation.genuie
            self?.updateState { current in
                var current = current
                current.presentation_emoticon = emoticon
                current.presentation_genuie = genuie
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
                        if let wallpaper = current.bespoke_wallpaper {
                            current.presentation = self?.cachedPresentation(current.presentation, withWallpaper: wallpaper) ?? current.presentation.withUpdatedWallpaper(wallpaper)
                        } else {
                            current.presentation = self?.cachedPresentation(current.presentation, withWallpaper: theme.wallpaper) ?? current.presentation.withUpdatedWallpaper(theme.wallpaper)
                        }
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
                return current
            }

            let presentation = self?.uiState.with { ($0.presentation_emoticon, $0.presentation )}
            if let presentation = presentation {
                self?.chatThemeValue.set(.single(presentation))
            }
            appearanceReady.set(true)
            if let state = translate {
                self?.chatInteraction.update({ current in
                    return current.withUpdatedTranslateState(.init(state))
                })
                self?.genericView.history.notifyScrollHandlers()
            }
        }))
        return ChatControllerAppearanceSignals(appearanceReady: appearanceReady, recommendedChannels: recommendedChannels, counters: counters, monoforumTopics: monoforumTopics)
    }
}
