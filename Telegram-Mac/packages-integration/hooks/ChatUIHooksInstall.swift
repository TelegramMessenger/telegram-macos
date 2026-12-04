import ImageDecodeXPC
import AppAnalytics
import AlertsUI
import TelegramContext
import Cocoa
import CoreLocation
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import CallsUI
import ChatUI
import ChatHistoryModel
import ChatListUI
import WebAppUI
import ImageCanvasUI
import InstantPageUI
import InputDataUI
import LoomCore
import PeerInfoUI
import AvatarEditorUI
import HiddenChats
import PreviewSenderUI
import PremiumUI
import StarsUI
import AudioPlayerUI
import BusinessUI
import CalendarUI
import ChatExportUI
import DateSelectorUI
import EntertainmentUI
import FilePanels
import GalleryUI
import GroupsInCommonUI
import InactiveChannelsUI
import InputView
import LocationUI
import PaymentsUI
import PeerMediaUI
import PollResultsUI
import ReportUI
import SelectColorUI
import SelectPeersUI
import ShareUI
import StatisticsUI
import ProxyUI
import SettingsUI
import TelegramMediaUtils
import TelegramUtils
import WallpaperUI
import GroupCallScreenUI
import ComposeUI
import TelegramTheme
import AboutFeatureUI

private func mapChatUIEmojiSelectedItem(_ item: ChatUIEmojiSelectedItem) -> EmojiesSectionRowItem.SelectedItem {
    let source: EmojiesSectionRowItem.SelectedItem.Source
    switch item.source {
    case let .builtin(emoji):
        source = .builtin(emoji)
    case let .custom(fileId):
        source = .custom(fileId)
    }
    let type: EmojiesSectionRowItem.SelectedItem.Selection
    switch item.type {
    case .normal:
        type = .normal
    case .transparent:
        type = .transparent
    }
    return EmojiesSectionRowItem.SelectedItem(source: source, type: type)
}

func installChatUIHooks() {
    ChatNavigationHooks.install(makeChatNavigationHooks())
    var hooks = ChatUIHooks(clearNotifies: { peerId, maxId in
        UNUserNotifications.current?.clearNotifies(peerId, maxId: maxId)
    }, closeEntertainmentPopover: { context in
        context.bindings.entertainmentViewController.closePopover()
    }, updateEntertainment: { context, chatInteraction in
        let controller = context.bindings.entertainmentViewController
        controller.update(with: chatInteraction)
        controller.prepareForPresentation()
    }, showMessageEffectsWindow: { context, peerId, selectedItems, react, view in
        let window = ReactionsWindowController(context.concrete, peerId: peerId, selectedItems: selectedItems.map(mapChatUIEmojiSelectedItem), react: react, moveTop: true, mode: .messageEffects)
        window.show(view)
    }, makeForwardMessagesShareModal: { context, messages, getMessages in
        return ShareModalController(ForwardMessagesObject(context.concrete, messages: messages, getMessages: getMessages))
    }, makeReplyForwardShareModal: { context, message, subject in
        return ShareModalController(ReplyForwardMessageObject(context.concrete, message: message, subject: subject))
    }, navigateToChat: { navigation, context, chatLocation in
        navigateToChat(navigation: navigation, context: context.concrete, chatLocation: chatLocation)
    }, navigateToChatWithFocus: { navigation, context, chatLocation, focusTarget, initialAction in
        navigateToChat(navigation: navigation, context: context.concrete, chatLocation: chatLocation, focusTarget: focusTarget, initialAction: initialAction)
    }, navigateToChatWithFocusAdditional: { navigation, context, chatLocation, focusTarget, initialAction, additional in
        navigateToChat(navigation: navigation, context: context.concrete, chatLocation: chatLocation, focusTarget: focusTarget, initialAction: initialAction, additional: additional)
    }, makeThreadPeerMediaController: { context, peerId, threadInfo, isBot in
        return PeerMediaLoomPage(context: context.concrete, peerId: peerId, threadInfo: threadInfo, isBot: isBot)
    }, makePeerMediaController: { context, peerId, isBot in
        return PeerMediaLoomPage(context: context.concrete, peerId: peerId, isBot: isBot)
    }, pushPeerInfo: { navigation, context, peerId, threadInfo, stories, mediaMode, albumId in
        PeerInfoController.push(navigation: navigation, context: context.concrete, peerId: peerId, threadInfo: threadInfo, stories: stories, mediaMode: mediaMode, albumId: albumId)
    }, showSingleStory: { context, storyId, initialId, emptyCallback in
        StoryModalController.ShowSingleStory(context: context.concrete, storyId: storyId, initialId: initialId, emptyCallback: emptyCallback)
    }, showStories: { context, isHidden, initialId, singlePeer in
        StoryModalController.ShowStories(context: context.concrete, isHidden: isHidden, initialId: initialId, singlePeer: singlePeer)
    }, showInlineAudioPlayer: { controller, context, attachVisible in
        let context = context.concrete
        let object = InlineAudioPlayerView.ContextObject(controller: controller, context: context, attachVisible: attachVisible)
        context.sharedContext.showInlinePlayer(object)
    }, getAudioPlayer: { context in
        return context.concrete.sharedContext.getAudioPlayer()
    }, makeInlineAudioPlayerContextObject: { controller, context, attachVisible in
        return InlineAudioPlayerView.ContextObject(controller: controller, context: context.concrete, attachVisible: attachVisible)
    }, makeSendAudioModal: { context, chatInteraction in
        return SendAudioModalController(context: context.concrete, chatInteraction: chatInteraction, audioPlayer: context.concrete.sharedContext.inlineAudioController)
    }, makePreviewSender: { urls, chatInteraction, asMedia, attributedString, analyticsContext in
        return PreviewSenderController(urls: urls, chatInteraction: chatInteraction, asMedia: asMedia, attributedString: attributedString, analyticsContext: analyticsContext, chatComposer: true)
    }, removeChatInteractively: { context, peerId, userId in
        return removeChatInteractively(context: context.concrete, peerId: peerId, userId: userId, offerDeleteForAll: true)
    }, removeThreadInteractively: { context, peerId, threadId, userId in
        return removeChatInteractively(context: context.concrete, peerId: peerId, threadId: threadId, userId: userId, offerDeleteForAll: true)
    }, joinChannel: { context, peerId in
        joinChannel(context: context.concrete, peerId: peerId)
    }, requestOrJoinGroupCall: { context, peerId, joinAs, initialCall, initialInfo, joinHash, reference in
        return requestOrJoinGroupCall(context: context.concrete, peerId: peerId, joinAs: joinAs, initialCall: initialCall, initialInfo: initialInfo, joinHash: joinHash, reference: reference) |> map { result -> ChatGroupCallJoinResult in
            switch result {
            case let .success(callContext):
                return .success(callContext)
            case .fail:
                return .fail
            case let .samePeer(callContext):
                return .samePeer(callContext)
            }
        }
    }, createVoiceChat: { context, peerId in
        createVoiceChat(context: context.concrete, peerId: peerId)
    }, createVoiceChatCanBeScheduled: { context, peerId, canBeScheduled in
        createVoiceChat(context: context.concrete, peerId: peerId, canBeScheduled: canBeScheduled)
    }, makeCodeSyntaxKey: { messageId, range, language, code, theme in
        return CodeSyntaxKey(messageId: messageId, range: range, language: language, code: code, theme: theme as! SyntaxterTheme)
    }, highlightCodeSyntax: { code, language, theme, completion in
        CodeSyntax.syntax(code: code, language: language, theme: theme as! SyntaxterTheme, completion: completion)
    }, editForumTopic: { peerId, data, threadId, context in
        ForumUI.editTopic(peerId, data: data, threadId: threadId, context: context.concrete)
    }, createForumTopic: { peerId, context in
        ForumUI.createTopic(peerId, context: context.concrete)
    }, getGroupCallPanelData: { context, peerId in
        return getGroupCallPanelData(context: context.concrete, peerId: peerId)
    }, savedMessagesChatListItems: { peerId, account in
        return combineLatest(chatListViewForLocation(chatListLocation: .savedMessagesChats(peerId: peerId), location: .Initial(0, nil), filter: nil, account: account), HiddenChatsContext.context(for: account).visibility) |> map { view, visibility in
            return view.list.items.filter { visibility.isVisible($0.renderedPeer.peerId) }.reversed()
        }
    }, forumChatListItems: { peerId, account in
        return chatListViewForLocation(chatListLocation: .forum(peerId: peerId), location: .Initial(0, nil), filter: nil, account: account) |> map {
            return $0.list.items.reversed()
        }
    }, botForumChatListItems: { peerId, account in
        return chatListViewForLocation(chatListLocation: .forum(peerId: peerId), location: .Initial(0, nil), filter: nil, account: account) |> map {
            return $0.list.items.reversed()
        } |> map {
            $0.isEmpty ? nil : $0
        }
    }, createGroupDirectly: { context, selectedPeers in
        createGroupDirectly(with: context.concrete, selectedPeers: selectedPeers)
    }, openSpamBot: { context, callback in
        execute(inapp: inAppLink.followResolvedName(link: "@spambot", username: "spambot", postId: nil, forceProfile: false, context: context.concrete, action: nil, callback: callback))
    }, generateLiveStreamBadge: { fontSize, outerColor in
        return generateLiveStreamBadge(fontSize: fontSize, outerColor: outerColor)
    }, showAboutCocoonModal: { context in
        showAboutCocoonModal(context: context.concrete)
    }, executeInAppLink: { url, context, openInfo in
        execute(inapp: inApp(for: url, context: context.concrete, openInfo: openInfo))
    }, appIsLocked: {
        return appDelegate?.isLocked()
    }, appIsLockedValue: {
        return appDelegate?.isLockedValue()
    })
    hooks.makeShareModal = { object in
        return ShareModalController(object)
    }
    hooks.makeForwardMessagesShareModalWithContext = { context, messages, getMessages, analyticsContext in
        let object = ForwardMessagesObject(context.concrete, messages: messages, getMessages: getMessages, analyticsContext: analyticsContext)
        return ShareModalController(object, analyticsContext: analyticsContext)
    }
    hooks.makeForwardMessagesShareModalWithSource = { context, messages, getMessages, analyticsContext, entry in
        let object = ForwardMessagesObject(context.concrete, messages: messages, getMessages: getMessages, analyticsContext: analyticsContext)
        let journey = AnalyticsForwardPickerJourney(context: object.forwardingAnalyticsContext, entry: entry)
        guard let controller = ShareModalController(object, analyticsContext: analyticsContext, forwardJourney: journey) else {
            journey.discard()
            return nil
        }
        return controller
    }
    hooks.makeForwardMessagesShareModalWithJourney = { context, messages, getMessages, analyticsContext, journey in
        let object = ForwardMessagesObject(context.concrete, messages: messages, getMessages: getMessages, analyticsContext: analyticsContext)
        guard let controller = ShareModalController(object, analyticsContext: analyticsContext, forwardJourney: journey) else {
            journey.discard()
            return nil
        }
        return controller
    }
    hooks.attachForwardJourney = { _, journey in
        journey.discard()
    }
    hooks.attachPreviewJourney = { controller, journey in
        PreviewSenderLoomLibrary.attachJourney(journey, to: controller)
    }
    hooks.navigateToChatWithContext = { navigation, context, location, focus, action, additional, analyticsContext in
        navigateToChat(navigation: navigation, context: context.concrete, chatLocation: location, focusTarget: focus, initialAction: action, additional: additional, analyticsContext: analyticsContext)
    }
    hooks.makePeerMediaControllerWithContext = { context, peerId, thread, isBot, analyticsContext in
        PeerMediaLoomPage(context: context.concrete, peerId: peerId, threadInfo: thread, isBot: isBot, analyticsContext: analyticsContext)
    }
    hooks.pushPeerInfoWithContext = { navigation, context, peerId, thread, stories, mode, album, analyticsContext in
        PeerInfoController.push(navigation: navigation, context: context.concrete, peerId: peerId, threadInfo: thread, stories: stories, mediaMode: mode, albumId: album, analyticsContext: analyticsContext)
    }
    hooks.showSingleStoryWithContext = { context, storyId, initialId, emptyCallback, analyticsContext in
        StoryModalController.ShowSingleStory(context: context.concrete, storyId: storyId, initialId: initialId, emptyCallback: emptyCallback, analyticsContext: analyticsContext)
    }
    hooks.showStoriesWithContext = { context, isHidden, initialId, singlePeer, analyticsContext in
        StoryModalController.ShowStories(context: context.concrete, isHidden: isHidden, initialId: initialId, singlePeer: singlePeer, analyticsContext: analyticsContext)
    }
    hooks.bindPreviewSendValidation = { controller, isCurrent in
        PreviewSenderLoomLibrary.bindSendSourceValidation(isCurrent, to: controller)
    }
    hooks.forumSidebarToggleImage = { open in
        open ? NSImage(resource: .iconMonoforumToggleFilled) : NSImage(resource: .iconMonoforumToggle)
    }
    hooks.addForumMembers = { context, peerId in selectForumMembers(context: context.concrete, peerId: peerId) }
    hooks.makeForumSidebarRows = { context, onSelect in
        ForumSidebarRows(context: context as! AccountContext, onSelect: onSelect)
    }
    hooks.updateForumSidebarPane = { context, owner, controller, open in
        if context.isExternal {
            appDelegate?.supportAccountContextValue?.setForumSidebar(context: context.concrete, owner: owner, controller: controller, open: open)
            return
        }
        appDelegate?.enumerateApplicationContexts { applicationContext in
            if applicationContext.context.window === context.window {
                applicationContext.setForumSidebar(owner: owner, controller: controller, open: open)
            }
        }
    }
    ChatUIHooks.install(hooks)
}


private func starTransactionPurpose(_ purpose: ChatGiftTransactionPurpose) -> Star_TransactionPurpose {
    switch purpose {
    case .payment:
        return .payment
    case .gift:
        return .gift
    case .tonGift:
        return .tonGift
    case let .starGift(details):
        return .starGift(
            gift: details.gift,
            convertStars: details.convertStars,
            text: details.text,
            entities: details.entities,
            nameHidden: details.nameHidden,
            savedToProfile: details.savedToProfile,
            converted: details.converted,
            fromProfile: false,
            upgraded: details.upgraded,
            prepaidUpgradeHash: nil,
            transferStars: details.transferStars,
            canExportDate: details.canExportDate,
            reference: details.reference,
            sender: details.sender,
            saverId: details.saverId,
            canTransferDate: details.canTransferDate,
            canResaleDate: details.canResaleDate,
            dropOriginalDetailsStars: details.dropOriginalDetailsStars,
            canUpgrade: details.canUpgrade,
            number: details.number,
            isRefunded: details.isRefunded,
            canCraftAt: details.canCraftAt,
            craftChancePermille: details.craftChancePermille,
            upgradeStars: details.upgradeStars
        )
    }
}

private func makeChatNavigationHooks() -> ChatNavigationHooks {
    var hooks = ChatNavigationHooks()
    hooks.showBusinessIntroPremium = { context in
        prem(with: PremiumBoardingController(context: context, source: .business_intro), for: context.window)
    }
    hooks.showPremiumGift = { context, from, to, months, slug, unclaimed, morphSource in
        let controller = PremiumBoardingController(context: context, source: .gift(from: from, to: to, months: months, slug: slug, unclaimed: unclaimed))
        prem(with: controller, for: context.window, morphSource: morphSource)
    }
    hooks.showStarsAccount = { context in
        if let controller = Star_ListScreen(context: context, source: .account) {
            showModal(with: controller, for: context.window)
        }
    }
    hooks.openMarkdownDocument = { context, file in
        guard #available(macOS 12.0, *) else { return nil }
        return (markdownWebpage(context: context, file: file) |> deliverOnMainQueue).start(next: { result in
            if let (webPage, fileURL) = result {
                ChatNavigationHooks.shared.openBrowserTab(context, .instantView(url: fileURL.absoluteString, webPage: webPage, anchor: nil))
            }
        })
    }
    hooks.showGiftTransaction = { context, peer, transaction, purpose, reference, morphSource in
        if let controller = Star_TransactionScreen(context: context, fromPeerId: context.peerId, peer: peer, transaction: transaction, purpose: starTransactionPurpose(purpose), reference: reference) {
            showModal(with: controller, for: context.window, morphSource: morphSource)
        }
    }
    hooks.showCollectibleGift = { context, gift, transaction, purpose, acceptsOnchainGift, morphSource in
        if let controller = StarGift_Nft_Controller(context: context, gift: .unique(gift), source: .quickLook(nil, gift), transaction: transaction, purpose: purpose.map(starTransactionPurpose), acceptsOnchainGift: acceptsOnchainGift) {
            showModal(with: controller, for: context.window, morphSource: morphSource)
        }
    }
    hooks.giftPurchaseOfferConfirmationDetails = { context, gift, peer in
        (header: .init(id: "header", value: { initialSize, stableId, _ in
            TransferUniqueGiftHeaderItem(initialSize, stableId: stableId, gift: gift, toPeer: peer, context: context)
        }), footer: makeStarGiftAttributesFooter(gift: gift, includeValue: false))
    }
    hooks.allowsGiftOfferCurrency = { currency in
        currency == .stars || !StarsHooks.shared.restrictGiftResaleToStars
    }
    hooks.onchainGiftOfferActions = { context, message in
        guard let card = StarGiftOnchainOfferCard(message: message) else { return nil }
        let timestamp = context.timestamp
        func action(_ decision: StarGiftOnchainOfferDecision) -> (() -> Void)? {
            guard AppActions.isRegistered(.starsResolveOnchainGiftOffer), card.allows(decision, at: timestamp) else { return nil }
            return { AppActions.perform(.starsResolveOnchainGiftOffer, context, (card.messageId, decision)) }
        }
        let accept = StarsHooks.shared.restrictGiftResaleToStars ? nil : action(.accept)
        return ChatOnchainGiftOfferActions(originalMessageId: card.originalMessageId, accept: accept, decline: action(.decline), cancel: action(.cancel))
    }
    hooks.onchainGiftOfferDetails = starGiftOnchainOfferDetails
    hooks.onchainGiftOfferFiatEstimate = starGiftOnchainOfferFiatEstimate
    hooks.widgetWalletAvailable = { context in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return false }
        return widgetWalletAvailable(context)
    }
    hooks.openWidgetWallet = { context, message, call, complete in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { complete(.failure(.notAllowed)); return }
        openWidgetWallet(context: context, message: message, call: call, complete: complete)
    }
    hooks.openProfileWidgetWallet = { context, bot, call, complete in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { complete(.failure(.notAllowed)); return }
        openProfileWidgetWallet(context: context, bot: bot, call: call, complete: complete)
    }
    hooks.makeCalendarModal = { context, peerId, threadId, current, select in
        if threadId != nil || peerId.namespace == Namespaces.Peer.SecretChat || HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId) {
            return calendarModalController(context: context, peerId: nil, current: current, select: select)
        }
        return calendarModalController(context: context, peerId: peerId, current: current, select: select)
    }
    hooks.makeDateSelector = { context, defaultDate, repeatPeriod, mode, selectedAt, infoText in
        let selectorMode: DateSelectorMode
        switch mode {
        case let .schedule(peerId):
            selectorMode = .schedule(peerId)
        case let .date(title, doneTitle):
            selectorMode = .date(title: title, doneTitle: doneTitle)
        case let .dateAction(title, done, action):
            selectorMode = .dateAction(title: title, done: done, action: .init(string: action.string, callback: action.callback))
        }
        if let defaultDate {
            return DateSelectorModalController(context: context, defaultDate: defaultDate, repeatPeriod: repeatPeriod, mode: selectorMode, selectedAt: selectedAt, infoText: infoText)
        } else {
            return DateSelectorModalController(context: context, repeatPeriod: repeatPeriod, mode: selectorMode, selectedAt: selectedAt, infoText: infoText)
        }
    }
    hooks.pushGroupsInCommon = { context, peerId in
        if let controller = GroupsInCommonViewController(context: context, peerId: peerId, standalone: true) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    hooks.pushGroupsInCommonWithContext = { context, peerId, analyticsContext in
        if let controller = GroupsInCommonViewController(context: context, peerId: peerId, standalone: true, analyticsContext: analyticsContext) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    hooks.showInactiveChannelsOnJoin = { context in
        showInactiveChannels(context: context, source: .join)
    }
    hooks.showInactiveChannelsOnJoinWithContext = { context, analyticsContext in
        showInactiveChannels(context: context, source: .join, analyticsContext: analyticsContext)
    }
    hooks.pushMessageStats = { context, messageId in
        if let controller = MessageStatsController(context, subject: .messageId(messageId)) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    hooks.pushMessageStatsWithContext = { context, messageId, analyticsContext in
        if let controller = MessageStatsController(context, subject: .messageId(messageId), analyticsContext: analyticsContext) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    hooks.chatExportMenuTitle = {
        return chatExportMenuTitle()
    }
    hooks.showChatExport = { context, peer in
        showChatExportModal(context: context, peer: peer)
    }
    hooks.canExportChat = { peer, cachedData in
        return !chatExportIsRestricted(peer: peer, cachedData: cachedData)
    }
    hooks.showPaymentsReceipt = { context, messageId, invoice, window in
        if let receipt = PaymentsReceiptController(context: context, messageId: messageId, invoice: invoice) {
            showModal(with: receipt, for: window)
        }
    }
    hooks.showPaymentsCheckout = { context, messageId, invoice, window in
        if let checkout = PaymentsCheckoutController(context: context, source: .message(messageId), invoice: invoice) {
            showModal(with: checkout, for: window)
        }
    }
    hooks.showPaymentsReceiptWithContext = { context, messageId, invoice, window, analyticsContext in
        if let receipt = PaymentsReceiptController(context: context, messageId: messageId, invoice: invoice, analyticsContext: analyticsContext) {
            showModal(with: receipt, for: window)
        }
    }
    hooks.showPaymentsCheckoutWithContext = { context, messageId, invoice, window, analyticsContext in
        if let checkout = PaymentsCheckoutController(context: context, source: .message(messageId), invoice: invoice, analyticsContext: analyticsContext) {
            showModal(with: checkout, for: window)
        }
    }
    hooks.applyExternalProxy = { server, accountManager in
        applyExternalProxy(server, accountManager: accountManager)
    }
    hooks.showWallpaperPreview = { context, wallpaper, messageId, complete, window in
        guard let modal = WallpaperPreviewController(context, wallpaper: wallpaper, source: .message(messageId, nil), onComplete: { _ in
            complete()
        }) else { return }
        showModal(with: modal, for: window)
    }
    hooks.showChatWallpaperSelector = { context, wallpaper, peer, complete, window in
        guard let modal = ChatWallpaperModalController(context, selected: wallpaper, source: .chat(peer, nil), onComplete: { _ in
            complete()
        }) else { return }
        showModal(with: modal, for: window)
    }
    hooks.pushBusinessQuickReplies = { context in
        context.bindings.rootNavigation().push(BusinessQuickReplyController(context: context))
    }
    hooks.pushBusinessChatbot = { context in
        if let controller = BusinessChatbotController(context: context) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    hooks.openPhotoEditor = { context, image in
        let context = context as! AccountContext
        let resource: Signal<MediaResourceData, NoError>
        let isVideo: Bool
        let peerId = context.peerId
        if let video = image.videoRepresentations.last {
            resource = context.account.postbox.mediaBox.resourceData(video.resource)
            isVideo = true
        } else if let rep = image.representationForDisplayAtSize(.init(640, 640)) {
            resource = context.account.postbox.mediaBox.resourceData(rep.resource)
            isVideo = false
        } else {
            resource = .complete()
            isVideo = false
        }
        
        let photoDisposable = MetaDisposable()
        
        let updatePhoto:(Signal<NSImage, NoError>)->Void = { image in
            let signal = image |> mapToSignal {
                putToTemp(image: $0, compress: true)
            } |> deliverOnMainQueue
            _ = signal.start(next: { path in
                loadEditImageModalController(URL(fileURLWithPath: path), context: context, settings: .disableSizes(dimensions: .square, circle: true), doneString: L.modal.`set`, onResult: { path, _ in
                    let resource = LocalFileReferenceMediaResource(localFilePath: path.path, randomId: arc4random64())
                    let updateSignal = context.engine.accountData.updateAccountPhoto(resource: EngineMediaResource(resource), videoResource: nil, videoStartTimestamp: nil, markup: nil, mapResourceToAvatarSizes: { resource, representations in
                        return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    }) |> deliverOnMainQueue

                    photoDisposable.set(updateSignal.start(next: { result in
                        switch result {
                        case .complete:
                            showModalText(for: context.window, text: L.chatService.suggestSuccess)
                        default:
                            break
                        }
                    }, error: { error in
                        showModalText(for: context.window, text: L.unscoped.unknownError)
                    }))
                }) { controller in
                    guard let controller else { return }
                    showModal(with: controller, for: context.window, animationType: .scaleCenter)
                }
            })
        }
        
        
            
        let updateVideo:(Signal<VideoAvatarGeneratorState, NoError>) -> Void = { signal in
                            
            let updateSignal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> = signal
            |> castError(UploadPeerPhotoError.self)
            |> mapToSignal { state in
                switch state {
                case .error:
                    return .fail(.generic)
                case .start:
                    return .next(.progress(0))
                case let .progress(value):
                    return .next(.progress(value * 0.2))
                case let .complete(thumb, video, keyFrame):
                    let (thumbResource, videoResource) = (LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true),
                                                          LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true))
                    return context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(thumbResource)), video: context.engine.peers.uploadedPeerVideo(resource: EngineMediaResource(videoResource)) |> map(Optional.init), videoStartTimestamp: keyFrame, mapResourceToAvatarSizes: { resource, representations in
                        return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    }) |> map { result in
                        switch result {
                        case let .progress(current):
                            return .progress(0.2 + (current * 0.8))
                        default:
                            return result
                        }
                    }
                }
            } |> deliverOnMainQueue
            photoDisposable.set(updateSignal.start(next: { result in
                switch result {
                case .complete:
                    showModalText(for: context.window, text: L.chatService.suggestSuccess)
                default:
                    break
                }
            }, error: { error in
                showModalText(for: context.window, text: L.unscoped.unknownError)
            }))
        }
        
        let data = resource |> filter { $0.complete } |> take(1)
        
        _ = showModalProgress(signal: data, for: context.window).start(next: { data in
            let ext: String
            if isVideo {
                ext = ".mp4"
            } else {
                ext = ".jpeg"
            }
            guard let path = MediaBoxContent.temporaryCopy(path: data.storagePath, fileName: data.storagePath.nsstring.lastPathComponent + ext) else {
                return
            }
            
            if isVideo {
                selectVideoAvatar(context: context, path: path, localize: "", signal: { signal in
                    updateVideo(signal)
                })
            } else {
                let decoded = Signal<NSImage, NoError> { subscriber in
                    if let image = NSImage(isolatedContentsOfFile: path) {
                        subscriber.putNext(image)
                    }
                    subscriber.putCompletion()
                    return EmptyDisposable
                } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
                updatePhoto(decoded)
            }
        })
    }
    hooks.reportSponsoredAd = { context, opaqueId, removeAd, window in
        _ = showModalProgress(signal: context.engine.messages.reportAdMessage(opaqueId: opaqueId, option: nil), for: window).startStandalone(next: { result in
            switch result {
            case .reported:
                showModalText(for: window, text: L.chatMessage.sponsoredReportAready)
            case .adsHidden:
                break
            case let .options(title, options):
                showComplicatedReport(context: context, title: title, info: L.chatMessage.sponsoredReportLearnMore, header: L.chatMessage.sponsoredReport, data: .init(subject: .list(options.map { .init(string: $0.text, id: $0.option) }), title: L.chatMessage.sponsoredReportOptionTitle), report: { report in
                    return context.engine.messages.reportAdMessage(opaqueId: opaqueId, option: report.id) |> `catch` { error in
                        return .single(.reported)
                    } |> deliverOnMainQueue |> map { result in
                        switch result {
                        case let .options(_, options):
                            return .init(subject: .list(options.map { .init(string: $0.text, id: $0.option) }), title: report.string)
                        case .reported:
                            showModalText(for: window, text: L.chatMessage.sponsoredReportSuccess)
                            removeAd()
                            return nil
                        case .adsHidden:
                            return nil
                        }
                    }
                })
            }
        }, error: { error in
            switch error {
            case .premiumRequired:
                prem(with: PremiumBoardingController(context: context, source: .no_ads, openFeatures: true), for: window)
            case .generic:
                break
            }
        })
    }
    hooks.reportMessages = { context, ids, title in
        reportComplicated(context: context, subject: .messages(ids), title: title)
    }
    hooks.selectChannelOwner = { context, peer, title, status in
        let behavior = SelectChannelOwnerBehavior(peerId: peer.id, peerChannelMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, limit: 1)
        return selectModalPeers(window: context.window, context: context, title: title, status: status, limit: 1, behavior: behavior) |> map { selected in
            return selected.first.map { ($0, behavior.participants[$0]?.participant) }
        }
    }
    hooks.selectRichTextButtonUser = { context, title in
        return selectModalPeers(window: context.window, context: context, title: title, settings: [.contacts, .remote, .bots], limit: 1)
        |> mapToSignal { ids -> Signal<Peer?, NoError> in
            guard let id = ids.first, id.namespace == Namespaces.Peer.CloudUser else { return .single(nil) }
            return context.account.postbox.transaction { transaction -> Peer? in
                guard let peer = transaction.getPeer(id) as? TelegramUser else { return nil }
                return peer
            }
        }
    }
    hooks.selectSpecificPeer = { context, peerType, messageId, buttonId, maxQuantity in
        selectSpecificPeer(context: context, peerType: peerType, messageId: messageId, buttonId: buttonId, maxQuantity: maxQuantity)
    }
    hooks.makeSelectColorController = { context, peer in
        return SelectColorController(context: context, peer: peer)
    }
    hooks.generateChatThemeThumb = { palette, bubbled, backgroundMode in
        return generateChatThemeThumb(palette: palette, bubbled: bubbled, backgroundMode: backgroundMode)
    }
    hooks.showChatGallery = { context, message, delegate, interactions, type, reversed, chatMode, chatLocation, contextHolder, cachedPeerData in
        showChatGallery(context: context, message: message, delegate, interactions, type: galleryAppearType(type), reversed: reversed, chatMode: chatMode, chatLocation: chatLocation, contextHolder: contextHolder, cachedPeerData: cachedPeerData)
    }
    hooks.showChatGalleryWithContext = { context, message, delegate, interactions, type, reversed, chatMode, chatLocation, contextHolder, cachedPeerData, analyticsContext in
        showChatGallery(context: context, message: message, delegate, interactions, type: galleryAppearType(type), reversed: reversed, chatMode: chatMode, chatLocation: chatLocation, contextHolder: contextHolder, cachedPeerData: cachedPeerData, analyticsContext: analyticsContext)
    }
    hooks.showPhotosGallery = { context, peerId, firstStableId, delegate, interactions in
        showPhotosGallery(context: context, peerId: peerId, firstStableId: firstStableId, delegate, interactions)
    }
    hooks.showInstantViewGallery = { context, medias, firstIndex, firstStableId, parent, delegate, interactions in
        showInstantViewGallery(context: context, medias: medias, firstIndex: firstIndex, firstStableId: firstStableId, parent: parent, delegate, interactions)
    }
    hooks.showGalleryMedia = { context, medias, parent, firstIndex, firstStableId, delegate, interactions in
        showGalleryMedia(context: context, medias: medias, parent: parent, firstIndex: firstIndex, firstStableId: firstStableId, delegate, interactions)
    }
    hooks.roundToStandardQuality = { size in
        return roundToStandardQuality(size: size)
    }
    hooks.startPhoneCall = { context, peerId, isVideo in
        return (phoneCall(context: context, peerId: peerId, isVideo: isVideo) |> deliverOnMainQueue).start(next: { result in
            applyUIPCallResult(context, result)
        })
    }
    hooks.requestConferenceCall = { context, info, reference in
        (AppActions.perform(.phoneCallRequestOrJoinConferenceCall, context, (info, reference)) ?? .single(.fail)) |> map { result in
            switch result {
            case let .success(callContext): return .success(callContext)
            case let .samePeer(callContext): return .samePeer(callContext)
            case .fail: return .fail
            }
        }
    }
    hooks.showJoinVoiceChatAlert = { context, data, peer, join, window in
        showModal(with: JoinVoiceChatAlertController(context: context, groupCall: data, peer: peer, join: join), for: window)
    }
    hooks.selectGroupCallJoiner = { context, peerId, completion in
        selectGroupCallJoiner(context: context, peerId: peerId, completion: completion)
    }
    hooks.applyGroupCallResult = { sharedContext, callContext in
        GroupCallUIHooks.shared.applyGroupCallResult(sharedContext, callContext)
    }
    hooks.showNewTodo = { chatInteraction, source, window, morphSource in
        let todoSource: NewTodoSourceType
        switch source {
        case .create:
            todoSource = .create
        case let .edit(message, taskId):
            guard message.media.contains(where: { $0 is TelegramMediaTodo }) else { return }
            todoSource = .edit(message, taskId: taskId)
        case let .addOption(message):
            guard message.media.contains(where: { $0 is TelegramMediaTodo }) else { return }
            todoSource = .addOption(message)
        }
        guard let modal = LoomScreens.modal(
            "poll.newtodo",
            context: chatInteraction.pollContext,
            native: ["chatInteraction": chatInteraction as any NewPollChatInteraction, "source": todoSource]
        ) as? LoomModalController else { return }
        if case .addOption = todoSource {
            modal.screen.analyticsScreen = .chatChecklistAddTask
        }
        showModal(with: modal, for: window, morphSource: morphSource)
    }
    hooks.showNewPoll = { chatInteraction, source, window, morphSource in
        let pollSource: NewPollSource
        switch source {
        case .new:
            pollSource = .new
        case let .addOption(messageId, existingOptions):
            pollSource = .addOption(messageId: messageId, existingOptions: existingOptions)
        }
        if let modal = NewPollController(chatInteraction: chatInteraction, source: pollSource) {
            showModal(with: modal, for: window, morphSource: morphSource)
        }
    }
    hooks.showPollResult = { context, message, option, window in
        if let modal = PollResultController(context: context, message: message, scrollToOption: option) {
            showModal(with: modal, for: window)
        }
    }
    hooks.showLocationPicker = { chatInteraction, window, morphSource in
        guard let picker = LocationModalController(chatInteraction, analyticsContext: chatInteraction.captureAnalyticsContext()) else { return }
        showModal(with: picker, for: window, morphSource: morphSource)
    }
    hooks.showLocationSelector = { chatInteraction, select, window in
        guard let picker = LocationModalController(chatInteraction, destination: .select, selectCallback: select) else { return }
        showModal(with: picker, for: window)
    }
    hooks.showLocationSelectorWithContext = { chatInteraction, select, window, analyticsContext in
        guard let picker = LocationModalController(chatInteraction, destination: .select, analyticsContext: analyticsContext, selectCallback: select) else { return }
        showModal(with: picker, for: window)
    }
    let browserTabData: (ChatBrowserTab) -> BrowserTabData.Data = { tab in
        let data: BrowserTabData.Data
        switch tab {
        case let .webapp(bot, peerId, buttonText, url, payload, threadId, replyTo, fromMenu):
            data = .webapp(bot: bot, peerId: peerId, buttonText: buttonText, url: url, payload: payload, threadId: threadId, replyTo: replyTo, fromMenu: fromMenu)
        case let .simple(bot, url, buttonText, source):
            data = .simple(bot: bot, url: url, buttonText: buttonText, source: source)
        case let .straight(bot, peerId, title, result):
            data = .straight(bot: bot, peerId: peerId, title: title, result: result)
        case let .instantView(url, webPage, anchor):
            data = .instantView(url: url, webPage: webPage, anchor: anchor)
        case let .game(url, peerId, messageId):
            data = .game(url: url, peerId: peerId, messageId: messageId)
        }
        return data
    }
    hooks.openBrowserTab = { context, tab in
        BrowserStateContext.get(context).open(tab: browserTabData(tab))
    }
    hooks.openBrowserTabWithContext = { context, tab, analyticsContext in
        BrowserStateContext.get(context).open(tab: browserTabData(tab), analyticsContext: analyticsContext)
    }
    hooks.installAttachMenuBot = { context, peer, completion in
        installAttachMenuBot(context: context, peer: peer, completion: completion)
    }
    hooks.installAttachMenuBotWithContext = { context, peer, analyticsContext, completion in
        installAttachMenuBot(context: context, peer: peer, analyticsContext: analyticsContext, completion: completion)
    }
    hooks.openJoinChatBotWebView = { context, botId, url, queryId, joinedPeerId in
        openJoinChatBotWebView(context: context, botId: botId, url: url, queryId: queryId, joinedPeerId: joinedPeerId)
    }
    hooks.openJoinChatBotWebViewWithContext = { context, botId, url, queryId, joinedPeerId, analyticsContext in
        openJoinChatBotWebView(context: context, botId: botId, url: url, queryId: queryId, joinedPeerId: joinedPeerId, analyticsContext: analyticsContext)
    }
    hooks.setPeerPhoto = { context, peerId in
        let context = context as! AccountContext
        let photoDisposable = MetaDisposable()

        let applyUpdate: (Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>) -> Void = { signal in
            photoDisposable.set((signal |> deliverOnMainQueue).start(error: { _ in
                showModalText(for: context.window, text: L.unscoped.unknownError)
            }, completed: {
                resetPeerPhotos(peerId: peerId)
            }))
        }

        let updatePhoto: (Signal<NSImage, NoError>) -> Void = { image in
            let signal = image |> mapToSignal {
                putToTemp(image: $0, compress: true)
            } |> deliverOnMainQueue
            _ = signal.start(next: { path in
                loadEditImageModalController(URL(fileURLWithPath: path), context: context, settings: .disableSizes(dimensions: .square, circle: true), doneString: L.modal.`set`, onResult: { path, _ in
                    let resource = LocalFileReferenceMediaResource(localFilePath: path.path, randomId: arc4random64())
                    let updateSignal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> = context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(resource)), mapResourceToAvatarSizes: { resource, representations in
                        return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    })
                    applyUpdate(updateSignal)
                }) { controller in
                    guard let controller else { return }
                    showModal(with: controller, for: context.window, animationType: .scaleCenter)
                }
            })
        }

        let updateVideo: (Signal<VideoAvatarGeneratorState, NoError>) -> Void = { signal in
            let updateSignal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> = signal
            |> castError(UploadPeerPhotoError.self)
            |> mapToSignal { state in
                switch state {
                case .error:
                    return .fail(.generic)
                case .start:
                    return .next(.progress(0))
                case let .progress(value):
                    return .next(.progress(value * 0.2))
                case let .complete(thumb, video, keyFrame):
                    let (thumbResource, videoResource) = (LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true),
                                                          LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true))
                    return context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(thumbResource)), video: context.engine.peers.uploadedPeerVideo(resource: EngineMediaResource(videoResource)) |> map(Optional.init), videoStartTimestamp: keyFrame, mapResourceToAvatarSizes: { resource, representations in
                        return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    }) |> map { result in
                        switch result {
                        case let .progress(current):
                            return .progress(0.2 + (current * 0.8))
                        default:
                            return result
                        }
                    }
                }
            }
            applyUpdate(updateSignal)
        }

        filePanel(with: photoExts + videoExts, allowMultiple: false, canChooseDirectories: false, for: context.window, completion: { paths in
            guard let path = paths?.first else { return }
            isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
                if let image {
                    updatePhoto(.single(image))
                } else {
                    selectVideoAvatar(context: context, path: path, localize: "", signal: { signal in
                        updateVideo(signal)
                    })
                }
            }
        })
    }
    let editImageWithEvents: (any AccountContextProtocol, URL, OpaqueEditedImageData?, AnalyticsContext, @escaping () -> Void, @escaping () -> Void) -> Signal<(URL, OpaqueEditedImageData?), NoError> = { context, url, defaultData, analyticsContext, cancelled, dismissed in
        let context = context as! AccountContext
        let decoded = Signal<CGImage?, NoError> { subscriber in
            subscriber.putNext(NSImage(isolatedContentsOf: url)?._cgImage)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue
        return decoded |> mapToSignal { image -> Signal<(URL, OpaqueEditedImageData?), NoError> in
            guard let image else {
                dismissed()
                return .complete()
            }
            return Signal { subscriber in
                let active = Atomic(value: true)
                let presentation = analyticsContext.beginPresentation()
                guard let controller = EditImageModalController(url, context: context, defaultData: defaultData?.unwrap(as: EditedImageData.self), decodedImage: image, analyticsContext: analyticsContext, onResult: { resultUrl, editedData in
                    guard active.swap(false) else { return }
                    subscriber.putNext((resultUrl, editedData.map(OpaqueEditedImageData.init)))
                    subscriber.putCompletion()
                }, onCancelled: cancelled, onClose: {
                    dismissed()
                    if active.swap(false) {
                        subscriber.putCompletion()
                    }
                }) else {
                    presentation.end()
                    dismissed()
                    subscriber.putCompletion()
                    return EmptyDisposable
                }
                let onDeinit = controller.onDeinit
                controller.onDeinit = {
                    onDeinit?()
                    dismissed()
                    presentation.end()
                }
                showModal(with: controller, for: context.window, animationType: .scaleCenter)
                return ActionDisposable {
                    _ = active.swap(false)
                }
            }
        }
    }
    hooks.editImageWithEvents = editImageWithEvents
    hooks.editImageWithContext = { context, url, defaultData, analyticsContext in
        editImageWithEvents(context, url, defaultData, analyticsContext, {}, {})
    }
    hooks.editImage = { context, url, defaultData in
        editImageWithEvents(context, url, defaultData, Analytics.shared.unresolvedContext(), {}, {})
    }
    #if DEBUG
    hooks.showFirstGramsModal = { context, window in
        showFirstGramsModal(context: context, window: window)
    }
    #endif
    return hooks
}

private func galleryAppearType(_ type: ChatGalleryAppearType) -> GalleryAppearType {
    switch type {
    case .alone:
        return .alone
    case .history:
        return .history
    case let .profile(peerId):
        return .profile(peerId)
    case .secret:
        return .secret
    case .recentDownloaded:
        return .recentDownloaded
    case let .messages(messages):
        return .messages(messages)
    }
}

extension ChatInteraction: @retroactive LocationChatInteraction {
    public var locationContext: (any AccountContextProtocol) {
        return self.interactionContext
    }
    public var locationPeerId: PeerId {
        return self.peerId
    }
    public func sendPickedLocation(_ coordinate: CLLocationCoordinate2D, _ venue: MapVenue?) {
        self.sendLocation(coordinate, venue)
    }
}

extension ChatInteraction: @retroactive NewPollChatInteraction {
    public var pollContext: (any AccountContextProtocol) {
        return self.interactionContext
    }
    public var pollPeerId: PeerId {
        return self.peerId
    }
    public var pollMainPeer: Peer? {
        return self.presentation.mainPeer
    }
    public func sendPollMedias(_ medias: [Media], _ caption: ChatTextInputState, _ isCollage: Bool, _ additionText: ChatTextInputState?, _ silent: Bool, _ atDate: NewPollSchedule?, _ isSpoiler: Bool, _ messageEffect: AvailableMessageEffects.MessageEffect?, _ leadingText: Bool) {
        self.sendMedias(medias, caption, isCollage, additionText, silent, atDate.flatMap { ChatInteraction.Schedule(date: $0.date, repeatPeriod: $0.repeatPeriod) }, isSpoiler, messageEffect, leadingText)
    }
    public func appendPollOption(_ messageId: MessageId, _ option: TelegramMediaPollOption) {
        self.addPollOption(messageId, option)
    }
}

extension MediaPreviewEditControl: @retroactive ChatMediaEditControl {}
