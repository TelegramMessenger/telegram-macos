import ImageDecodeXPC
import AppAnalytics
import TelegramContext
import Cocoa
import WalletUI
import CoreLocation
import LoomAppKit; import FoundationUtils
import Postbox
import TelegramCore
import SwiftSignalKit
import CallsUI
import ChatUI
import ChatHeaderPanels
import TelegramCoreBackend
import ChatHistoryModel
import ChatListUI
import WebAppUI
import ImageCanvasUI
import InstantPageRendering
import InputDataUI
import LoomCore
import PeerInfoUI
import AvatarEditorUI
import HiddenChats
import PreviewSenderUI
import PremiumUI
import StarsUI
import FeatureScreensUI
import ChatExportUI
import EntertainmentUI
import GalleryUI
import InputView
import PeerMediaUI
import PollResultsUI
import PeerModerationUI
import StatisticsUI
import TelegramMedia
import TelegramUtils
import GroupCallScreenUI
import TelegramTheme
private func mapGroupCallJoinResult(_ result: RequestOrJoinGroupCallResult) -> ChatGroupCallJoinResult {
    switch result {
    case let .success(callContext): return .success(callContext)
    case .fail: return .fail
    case let .samePeer(callContext): return .samePeer(callContext)
    }
}

func installChatUIHooks() {
    ChatHeaderPanelsHooks.bindTransfers = { ($0 as? AccountContext)?.loomAppData.bindTransfers(resource: $1, fetch: $2) ?? ("", {}) }
    ChatInputUIHooks.bindAudio = { ($0 as? AccountContext)?.loomAppData.bindTransfers(resource: $1, play: $2) ?? ("", {}) }
    ChatNavigationHooks.install(makeChatNavigationHooks())
    ChatHeaderState.MonoforumData.snapshot = { items, peer, monochrome, media in
        LoomAppDataAccountBackend.topicSnapshot(items, peer: peer, monochrome: monochrome, title: { $0.displayTitle }, pin: { $0.chatListIndex.pinningIndex }, media: media)
    }
    var hooks = ChatUIHooks()
    hooks.sponsoredHistory = { $0.concrete.loomAppData.sponsoredHistory($1) }
    hooks.inlineResults = { $0.concrete.loomAppData.inlineResults }
    hooks.draftMessages = { $0.concrete.loomAppData.draftMessages() }
    hooks.closeEntertainmentPopover = { context in context.bindings.entertainmentViewController.closePopover() }
    hooks.updateEntertainment = { context, chatInteraction in
        let panel = EntertainmentPanel.binding(context.bindings.entertainmentViewController)
        panel?.update(with: chatInteraction)
        panel?.prepareForPresentation()
    }
    hooks.presentForwardPicker = { context, messages, getMessages, origin, entry, journey in
        let object = ForwardMessagesObject(context.concrete, messages: messages, getMessages: getMessages, analyticsContext: origin)
        let tracking = journey ?? entry.map { AnalyticsForwardPickerJourney(context: object.forwardingAnalyticsContext, entry: $0) }
        guard let modal = LoomScreens.modal("share.modal", context: object.context, native: ["share": object, "analyticsContext": origin as Any, "forwardJourney": tracking as Any]) else {
            tracking?.discard()
            return
        }
        var resolved = origin
        if !origin.isExcluded, let child = modal.analyticsContext {
            let captured = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: child)
            if captured.isExcluded || captured.scope == nil { resolved = captured }
        }
        modal.analyticsContext = resolved
        LoomScreens.present(modal, for: context.window)
    }
    hooks.showShare = { context, object, beforePresent in
        guard let modal = LoomScreens.modal("share.modal", context: object.context, native: ["share": object]) else { return }
        beforePresent()
        LoomScreens.present(modal, for: context.window)
    }
    hooks.showReplyForward = { context, message, subject, resetCurrent in
        let object = ReplyForwardMessageObject(context.concrete, message: message, subject: subject)
        object.resetCurrent = resetCurrent
        if let modal = LoomScreens.modal("share.modal", context: object.context, native: ["share": object]) { LoomScreens.present(modal, for: context.window) }
    }
    hooks.openChat = { source, context, location, focus, action, additional, origin in
        navigateToChat(navigation: source == nil ? context.bindings.rootNavigation() : source?.navigationController, context: context.concrete, chatLocation: location, focusTarget: focus, initialAction: action, additional: additional, analyticsContext: origin)
    }
    hooks.pushPeerMedia = { source, context, peerId, thread, inherited in
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: inherited)
        let presentation = origin.beginPresentation()
        let page = LoomScreens.controller("peerinfo.media", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], native: ["thread": thread as Any, "analytics": origin]) as? LoomScreenHost
        presentation.end()
        guard let page else { return }
        if let current = page.analyticsContext, current.isExcluded || (!origin.isExcluded && current.scope?.isValid != true) {
            page.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
        } else {
            page.analyticsContext = origin
        }
        (source?.navigationController ?? context.bindings.rootNavigation()).push(page)
    }
    hooks.pushPeerInfo = { source, context, peerId, threadInfo, stories, mediaMode, albumId, origin in
        PeerInfoSession.push(navigation: source?.navigationController ?? context.bindings.rootNavigation(), context: context.concrete, peerId: peerId, threadInfo: threadInfo, stories: stories, mediaMode: mediaMode, albumId: albumId, analyticsContext: origin)
    }
    hooks.showInlineAudioPlayer = { controller, context, attachVisible in
        let context = context.concrete
        context.sharedContext.showInlinePlayer(InlineAudioPlayer(controller: controller, context: context, attachVisible: attachVisible))
    }
    hooks.restoreInlineAudioPlayer = { navigation, controller, context, attachVisible in InlineAudioPlayer(controller: controller, context: context.concrete, attachVisible: attachVisible).show(in: navigation) }
    hooks.showSendAudio = { context, chatInteraction, region in
        LoomScreens.present(LoomScreens.modal("peermedia.sendaudio", context: context, native: ["chatInteraction": chatInteraction]), for: context.window, morphRegion: region)
    }
    hooks.showPreviewSender = { urls, chatInteraction, asMedia, caption, origin, journey, validate, region in
        let modal = LoomScreens.modal("media.preview_sender", context: chatInteraction.context, state: ["asMedia": .bool(asMedia), "chatComposer": true],
            native: ["urls": urls, "interaction": chatInteraction, "caption": caption as Any, "analyticsContext": origin])
        guard let preview = AttachmentComposer.validated(modal, journey: journey, validate: validate) else { return }
        LoomScreens.present(preview, for: chatInteraction.context.window, source: .region(region))
    }
    hooks.removeChatInteractively = { context, peerId, threadId, userId in
        removeChatInteractively(context: context.concrete, peerId: peerId, threadId: threadId, userId: userId, offerDeleteForAll: true)
    }
    hooks.requestOrJoinGroupCall = { context, peerId, joinAs, initialCall, initialInfo, joinHash, reference in
        requestOrJoinGroupCall(context: context.concrete, peerId: peerId, joinAs: joinAs, initialCall: initialCall, initialInfo: initialInfo, joinHash: joinHash, reference: reference) |> map(mapGroupCallJoinResult)
    }
    hooks.createVoiceChat = { context, peerId, canBeScheduled in createVoiceChat(context: context.concrete, peerId: peerId, canBeScheduled: canBeScheduled) }
    hooks.editForumTopic = { peerId, data, threadId, context in ForumUI.editTopic(peerId, data: data, threadId: threadId, context: context.concrete) }
    hooks.createForumTopic = { peerId, context in ForumUI.createTopic(peerId, context: context.concrete) }
    hooks.getGroupCallPanelData = { context, peerId in getGroupCallPanelData(context: context.concrete, peerId: peerId) }
    hooks.createGroupDirectly = { context, selectedPeers in createGroupDirectly(with: context.concrete, selectedPeers: selectedPeers) }
    hooks.openSpamBot = { context, callback in
        execute(inapp: inAppLink.followResolvedName(link: "@spambot", username: "spambot", postId: nil, forceProfile: false, context: context.concrete, action: nil, callback: callback))
    }
    AppActions.register(.chatExecuteInAppLink) { context, input in execute(inapp: inApp(for: input.0, context: context.concrete, openInfo: input.1)) }
    hooks.appIsLocked = { appDelegate.map { $0.sharedApplicationContextValue?.notificationManager.isLockedValue ?? .single(false) } }
    hooks.appIsLockedValue = { appDelegate.map { $0.sharedApplicationContextValue?.notificationManager.isLocked ?? false } }
    hooks.showSingleStory = { StoryModalController.ShowSingleStory(context: $0.concrete, storyId: $1, initialId: $2, emptyCallback: $3, analyticsContext: $4, waiting: ambientInlineWait($0.window)) }
    hooks.showStories = { StoryModalController.ShowStories(context: $0.concrete, isHidden: $1, initialId: $2, singlePeer: $3, analyticsContext: $4) }
    hooks.addForumMembers = { selectForumMembers(context: $0.concrete, peerId: $1) }
    hooks.makeForumSidebarRows = { context, select in ForumSidebarRows(context: context.concrete, onSelect: select, savedMedia: { savedMediaDirectory(context: context.concrete) }) }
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

private func makeOnchainGiftOfferActions(context: any AccountContextProtocol, message: Message) -> ChatOnchainGiftOfferActions? {
    guard let card = StarGiftOnchainOfferCard(message: message) else { return nil }
    let timestamp = context.timestamp
    func action(_ decision: StarGiftOnchainOfferDecision) -> (() -> Void)? {
        guard #available(macOS 10.15, *), card.allows(decision, at: timestamp) else { return nil }
        let action: WalletGiftOfferDecision
        switch decision {
        case .accept: action = .accept
        case .decline: action = .decline
        case .cancel: action = .cancel
        }
        return { WalletUI.resolveStarGiftOnchainOffer(context: context, messageId: card.messageId, decision: action, hooks: walletOnchainGiftHooks) }
    }
    let accept = StarsHooks.shared.restrictGiftResaleToStars ? nil : action(.accept)
    return ChatOnchainGiftOfferActions(originalMessageId: card.originalMessageId, accept: accept, decline: action(.decline), cancel: action(.cancel))
}

private func showChatDateSelector(
    context: any AccountContextProtocol,
    defaultDate: Date?,
    repeatPeriod: Int32?,
    mode: ChatDateSelectorMode,
    selectedAt: @escaping (Date, Int32?) -> Void,
    infoText: String?,
    analyticsContext: AnalyticsContext
) {
    let selectorMode: DateSelectorMode
    switch mode {
    case let .schedule(peerId):
        selectorMode = .schedule(peerId)
    case let .date(title, doneTitle):
        selectorMode = .date(title: title, doneTitle: doneTitle)
    case let .dateAction(title, doneTitleKey, action):
        selectorMode = .dateAction(title: title, doneTitleKey: doneTitleKey, action: .init(string: action.string, callback: action.callback))
    }
    let controller = LoomScreens.modal("app.date_picker", context: context, state: ["start": defaultDate.map { .double($0.timeIntervalSince1970) } ?? .null, "period": repeatPeriod.map { .int(Int($0)) } ?? .null, "info": .string(infoText ?? "")], native: ["mode": selectorMode, "selected": selectedAt])
    controller?.analyticsContext = analyticsContext
    LoomScreens.present(controller, for: context.window)
}

func avatarPhotoResource(_ path: String) -> EngineMediaResource {
    EngineMediaResource(LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64()))
}

func uploadAvatarPhoto(context: AccountContext, peerId: PeerId?, path: String) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
    let resource = avatarPhotoResource(path)
    let sizes: (EngineMediaResource, [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> = { mapResourceToAvatarSizes(engine: context.engine, resource: $0, representations: $1) }
    if let peerId {
        return context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: resource), mapResourceToAvatarSizes: sizes)
    }
    return context.engine.accountData.updateAccountPhoto(resource: resource, videoResource: nil, videoStartTimestamp: nil, markup: nil, mapResourceToAvatarSizes: sizes)
}

private func editAvatar(context: AccountContext, peerId: PeerId?, path: String, image: CGImage?) {
    let upload = MetaDisposable()
    func apply(_ signal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>) {
        upload.set((signal |> deliverOnMainQueue).start(next: { result in
            if peerId == nil, case .complete = result {
                LoomAppUI.toast(L.chatService.suggestSuccess, for: context.window)
            }
        }, error: { _ in
            LoomAppUI.toast(L.unscoped.unknownError, for: context.window)
        }, completed: {
            if let peerId { resetPeerPhotos(peerId: peerId) }
        }))
    }
    if let image {
        _ = (putToTemp(image: image, compress: true) |> deliverOnMainQueue).start(next: { path in
            let url = URL(fileURLWithPath: path)
            isolatedEditorImage(contentsOf: url) { image in
                guard let image else { return }
                LoomScreens.open("avatar.editimage", context: context, state: ["avatar": true, "doneString": .string(L.modal.`set`)], native: ["url": url, "image": image], style: .alert) { result in
                    if let path = result.fileURL?.path { apply(uploadAvatarPhoto(context: context, peerId: peerId, path: path)) }
                }
            }
        })
    } else {
        selectVideoAvatar(context: context, path: path, localize: "", signal: { state in
            apply(state |> castError(UploadPeerPhotoError.self) |> mapToSignal { state in
                switch state {
                case .error: return .fail(.generic)
                case .start, .progress: return .never()
                case let .complete(thumb, video, keyFrame):
                    let peers = context.engine.peers
                    func temporary(_ path: String) -> EngineMediaResource {
                        EngineMediaResource(LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true))
                    }
                    return peers.updatePeerPhoto(
                        peerId: peerId ?? context.peerId,
                        photo: peers.uploadedPeerPhoto(resource: temporary(thumb)),
                        video: peers.uploadedPeerVideo(resource: temporary(video)) |> map(Optional.init),
                        videoStartTimestamp: keyFrame,
                        mapResourceToAvatarSizes: { mapResourceToAvatarSizes(engine: context.engine, resource: $0, representations: $1) }
                    )
                }
            })
        })
    }
}

private func openSuggestedPhotoEditor(context: any AccountContextProtocol, image: TelegramMediaImage, finished: @escaping () -> Void) {
    let context = context as! AccountContext
    let video = image.videoRepresentations.last
    let resource = video?.resource ?? image.representationForDisplayAtSize(.init(640, 640))?.resource
    let data = resource.map { context.account.postbox.mediaBox.resourceData($0) } ?? .complete()
    let progress = LoomSpinnerBinding.current
    let ready = data |> filter { $0.complete } |> take(1) |> deliverOnMainQueue |> afterDisposed(finished)
    let download = withLoomSpinner(ready, progress: progress, window: context.window, delay: LoomSpinnerBinding.control).start(next: { data in
        let ext = video == nil ? ".jpeg" : ".mp4"
        guard let path = MediaBoxContent.temporaryCopy(path: data.storagePath, fileName: data.storagePath.nsstring.lastPathComponent + ext) else { return }
        if video != nil {
            editAvatar(context: context, peerId: nil, path: path, image: nil)
        } else {
            ImageDecodeClient.synchronousQueue.async {
                guard let image = isolatedCGImage(contentsOf: URL(fileURLWithPath: path)) else { return }
                Queue.mainQueue().async { editAvatar(context: context, peerId: nil, path: path, image: image) }
            }
        }
    })
    progress?.bind(download)
}

private func setPeerPhotoFromPanel(context: any AccountContextProtocol, peerId: PeerId) {
    let context = context as! AccountContext
    filePanel(with: photoExts + videoExts, allowMultiple: false, canChooseDirectories: false, for: context.window, completion: { paths in
        guard let path = paths?.first else { return }
        isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
            editAvatar(context: context, peerId: peerId, path: path, image: image)
        }
    })
}

private func reportSponsoredAd(context: any AccountContextProtocol, opaqueId: Data, removeAd: @escaping () -> Void, window: Window, finished: @escaping () -> Void) {
    func listData(_ options: [ReportAdMessageResult.Option], title: String) -> ComplicatedReport {
        .init(subject: .list(options.map { .init(string: $0.text, id: $0.option) }), title: title)
    }
    let options = context.engine.messages.reportAdMessage(opaqueId: opaqueId, option: nil) |> deliverOnMainQueue |> afterDisposed(finished)
    _ = pendingToast(options, for: window).startStandalone(next: { result in
        switch result {
        case .reported:
            LoomAppUI.toast(L.chatMessage.sponsoredReportAready, for: window)
        case .adsHidden:
            break
        case let .options(title, options):
            showComplicatedReport(context: context, title: title, info: L.chatMessage.sponsoredReportLearnMore, header: L.chatMessage.sponsoredReport, data: listData(options, title: L.chatMessage.sponsoredReportOptionTitle), report: { report in
                context.engine.messages.reportAdMessage(opaqueId: opaqueId, option: report.id) |> `catch` { _ in
                    .single(.reported)
                } |> deliverOnMainQueue |> map { result in
                    switch result {
                    case let .options(_, options):
                        return listData(options, title: report.string)
                    case .reported:
                        LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: window)
                        removeAd()
                        return nil
                    case .adsHidden:
                        return nil
                    }
                }
            })
        }
    }, error: { error in
        if case .premiumRequired = error {
            prem(with: LoomScreens.controller("premium.boarding", context: context, state: ["sourceName": "noAds", "openFeatures": .bool(true)]), for: window)
        }
    })
}

private func showNewTodoModal(chatInteraction: ChatInteraction, source: ChatTodoSource, window: Window, morphRegion: (() -> ModalMorphRegion?)?) {
    let todoSource: NewTodoSourceType
    switch source {
    case .create:
        todoSource = .create
    case let .edit(message, taskId):
        todoSource = .edit(message, taskId: taskId)
    case let .addOption(message):
        todoSource = .addOption(message)
    }
    guard let modal = todoSource.modal(chatInteraction) else { return }
    if case .addOption = todoSource {
        modal.screen.analyticsScreen = .chatChecklistAddTask
    }
    LoomScreens.present(modal, for: window, source: morphRegion.map(LoomModalSource.region) ?? .automatic)
}

private func browserTabData(_ tab: ChatBrowserTab) -> BrowserTabData.Data {
    switch tab {
    case let .webapp(bot, peerId, buttonText, url, payload, threadId, replyTo, fromMenu):
        return .webapp(bot: bot, peerId: peerId, buttonText: buttonText, url: url, payload: payload, threadId: threadId, replyTo: replyTo, fromMenu: fromMenu)
    case let .simple(bot, url, buttonText, source):
        return .simple(bot: bot, url: url, buttonText: buttonText, source: source)
    case let .straight(bot, peerId, title, result):
        return .straight(bot: bot, peerId: peerId, title: title, result: result)
    case let .instantView(url, webPage, anchor):
        return .instantView(url: url, webPage: webPage, anchor: anchor)
    case let .game(url, peerId, messageId):
        return .game(url: url, peerId: peerId, messageId: messageId)
    }
}

private func editImage(
    context: any AccountContextProtocol,
    url: URL,
    defaultData: OpaqueEditedImageData?,
    analyticsContext: AnalyticsContext,
    cancelled: @escaping () -> Void,
    dismissed: @escaping () -> Void
) -> Signal<(URL, OpaqueEditedImageData?), NoError> {
    let context = context as! AccountContext
    let decoded = Signal<CGImage?, NoError> { subscriber in
        subscriber.putNext(isolatedCGImage(contentsOf: url))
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
            let edits = Atomic<(any Equatable)?>(value: nil)
            let opened = LoomScreens.open("avatar.editimage", context: context, native: ["url": url, "image": image,
                "data": defaultData?.unwrap(as: EditedImageData.self) as Any, "analyticsContext": analyticsContext, "edits": edits], style: .alert, onClose: {
                dismissed()
                if active.swap(false) { subscriber.putCompletion() }
            }) { result in
                if result == "cancelled" { cancelled() }
                guard let resultUrl = result.fileURL, active.swap(false) else { return }
                subscriber.putNext((resultUrl, edits.swap(nil).map { OpaqueEditedImageData($0) }))
                subscriber.putCompletion()
            }
            guard let controller = opened as? LoomScreenModal else {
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
            return ActionDisposable { _ = active.swap(false) }
        }
    }
}

private func makeChatNavigationHooks() -> ChatNavigationHooks {
    var hooks = ChatNavigationHooks()
    hooks.showPremiumGift = { prem(with: LoomScreens.controller("premium.boarding", context: $0, native: ["source": PremiumLogEventsSource.gift(from: $1, to: $2, months: $3, slug: $4, unclaimed: $5)]), for: $0.window) }
    hooks.showStarsAccount = { LoomScreens.present("stars.list", context: $0, native: ["source": Star_ListScreenSource.account], window: $0.window) }
    hooks.openMarkdownDocument = { context, file in
        guard #available(macOS 12.0, *) else { return nil }
        return (markdownWebpage(context: context, file: file) |> deliverOnMainQueue).start(next: { result in
            if let (webPage, fileURL) = result {
                ChatNavigationHooks.shared.openBrowserTab(context, .instantView(url: fileURL.absoluteString, webPage: webPage, anchor: nil))
            }
        })
    }
    hooks.showGiftTransaction = { LoomScreens.present("stars.transaction", context: $0, state: ["fromPeerId": .string(String($0.peerId.toInt64()))], native: ["peer": $1 as Any, "transaction": $2, "purpose": starTransactionPurpose($3), "reference": $4 as Any], window: $0.window) }
    hooks.showCollectibleGift = { LoomScreens.present(LoomScreens.modal("stars.gift.nft", context: $0, state: ["acceptsOnchainGift": .bool($4)], native: ["gift": StarGift.unique($1), "source": StarGiftNftSource.quickLook(nil, $1), "transaction": $2, "purpose": $3.map(starTransactionPurpose) as Any]), for: $0.window, morphRegion: $5) }
    hooks.onchainGiftOfferActions = makeOnchainGiftOfferActions
    hooks.onchainGiftOfferDetails = starGiftOnchainOfferDetails
    hooks.widgetWalletAvailable = { context in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return false }
        return widgetWalletAvailable(context)
    }
    hooks.openWidgetWallet = { context, message, call, complete in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { complete(.failure(.notAllowed)); return }
        openWidgetWallet(context: context, message: message, call: call, complete: complete)
    }
    hooks.showCalendar = { interaction, current, before, select in
        let context = interaction.interactionContext, peerId = interaction.peerId, threadId = interaction.chatLocation.threadId
        let hideHistory = threadId != nil || peerId.namespace == Namespaces.Peer.SecretChat || HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId)
        var state: [String: LoomCore.Value] = ["peerId": .string(hideHistory ? "" : String(peerId.toInt64())), "initialDate": .int(Int(current.timeIntervalSince1970)), "canSelectInitially": .bool(!hideHistory && peerId.namespace == Namespaces.Peer.CloudUser)]
        if LoomSkinHost.token("chatDateCalendar", screen: "calendar.modal") == 1 {
            let range = interaction.calendarBounds()
            if let first = range.first { state["earliest"] = .int(Int(Double(first) - context.timeDifference)) }
            if let last = range.last { state["latest"] = .int(Int(Double(last) - context.timeDifference)) }
        }
        guard let calendar = LoomScreens.modal("calendar.modal", context: context, state: state, onResult: { if let seconds = $0.asInt { select(Date(timeIntervalSince1970: TimeInterval(seconds))) } }) else { return false }
        before(); return LoomScreens.present(calendar, for: context.window)
    }
    hooks.showDateSelector = showChatDateSelector
    hooks.pushGroupsInCommon = { LoomScreens.open("profile.groupsincommon", context: $0, state: ["peerId": .string(String($1.toInt64())), "standalone": true], native: ["analyticsContext": $2 as Any], presentation: .push) }
    hooks.pushMessageStats = { LoomScreens.open("statistics.message", context: $0, state: ["peerId": .string(String($1.peerId.toInt64())), "postId": .string("message:\($1.peerId.toInt64()):\($1.namespace):\($1.id)")], native: ["analyticsContext": $2], presentation: .push) }
    hooks.chatExportMenuTitle = chatExportMenuTitle
    hooks.showChatExport = showChatExportModal(context:peer:)
    hooks.canExportChat = { !chatExportIsRestricted(peer: $0, cachedData: $1) }
    hooks.showPaymentsReceipt = {
        let preview = LoomMediaImages.invoice(context: $0, invoice: $2)
        LoomScreens.open("payments.receipt", context: $0, state: preview.state.merging(["messageId": .int(Int($1.id))]) { $1 }, native: ["peerId": $1.peerId, "images": preview.images, "analyticsContext": $3 as Any], window: $0.window)
    }
    hooks.applyExternalProxy = applyExternalProxy(_:accountManager:)
    hooks.showWallpaperPreview = { context, wallpaper, messageId, complete in
        LoomScreens.present("wallpaper.preview", context: context, native: ["wallpaper": wallpaper, "source": WallpaperSource.message(messageId, nil), "complete": { (_: TelegramWallpaper?) in complete() }], window: context.window)
    }
    hooks.showChatWallpaperSelector = { context, wallpaper, peer, complete in
        LoomScreens.present("wallpaper.picker", context: context, native: ["selected": wallpaper, "source": WallpaperSource.chat(peer, nil), "complete": { (_: TelegramWallpaper?) in complete() }], window: context.window)
    }
    var loadingPhotos = Set<MediaId>()
    hooks.openPhotoEditor = { context, image in
        guard loadingPhotos.insert(image.imageId).inserted else { return }
        openSuggestedPhotoEditor(context: context, image: image) { loadingPhotos.remove(image.imageId) }
    }
    var loadingReports = Set<Data>()
    hooks.reportSponsoredAd = { context, opaqueId, removeAd in
        guard loadingReports.insert(opaqueId).inserted else { return }
        reportSponsoredAd(context: context, opaqueId: opaqueId, removeAd: removeAd, window: context.window) { loadingReports.remove(opaqueId) }
    }
    hooks.selectChannelOwner = { context, peer, title, status in
        let participants = Atomic<[PeerId: RenderedChannelParticipant]>(value: [:])
        return LoomPeerPicker.present(window: context.window, context: context, title: title, status: status, source: .channelOwner(peerId: peer.id, manager: context.peerChannelMemberCategoriesContextsManager, participants: participants), limit: 1) |> map { selected in
            selected.first.map { id in (id, participants.with { $0[id]?.participant }) }
        }
    }
    hooks.selectSpecificPeer = LoomPeerPicker.selectSpecificPeer(context:peerType:messageId:buttonId:maxQuantity:)
    hooks.showChatGalleryWithContext = { showChatGallery(context: $0, message: $1, $2, $3, type: galleryAppearType($4), reversed: $5, chatMode: $6, chatLocation: $7, contextHolder: $8, cachedPeerData: $9, analyticsContext: $10) }
    hooks.showPhotosGallery = { showPhotosGallery(context: $0, peerId: $1, firstStableId: $2, ChatController.binding($3)?.genericView.bubblesView) }
    hooks.showInstantViewGallery = { showInstantViewGallery(context: $0, medias: $1.map(galleryInstantMedia), firstIndex: $2, firstStableId: $3, parent: $4, $5, $6) }
    hooks.showGalleryMedia = { showGalleryMedia(context: $0, medias: $1, parent: $2, firstIndex: $3, firstStableId: $4, $5, $6) }
    hooks.roundToStandardQuality = roundToStandardQuality(size:)
    hooks.startPhoneCall = { context, peerId, isVideo in
        (phoneCall(context: context, peerId: peerId, isVideo: isVideo) |> deliverOnMainQueue).start(next: { applyUIPCallResult(context, $0) })
    }
    hooks.requestConferenceCall = { requestOrJoinConferenceCall(context: $0, initialInfo: $1, reference: $2) |> map(mapGroupCallJoinResult) }
    hooks.showJoinVoiceChatAlert = { context, groupCall, peer, join in
        LoomScreens.present("calls.joinvoicechat", context: context, state: ["callTitle": groupCall.info?.title.map { .string($0) } ?? .null,
            "peerId": .string(String(peer.id.toInt64())), "participants": .int(groupCall.participantCount)], window: context.window, onResult: { _ in join() })
    }
    hooks.selectGroupCallJoiner = { selectGroupCallJoiner(context: $0, peerId: $1, completion: $2, waiting: ambientInlineWait($0.window, bound: true)) }
    hooks.applyGroupCallResult = { PhoneCallUIHooks.shared.applyGroupCallResult($0, $1) }
    hooks.showNewTodo = { showNewTodoModal(chatInteraction: $0, source: $1, window: $0.interactionContext.window, morphRegion: $2) }
    hooks.showNewPoll = { chatInteraction, source, morphRegion in
        let window = chatInteraction.interactionContext.window
        switch source {
        case .new: LoomScreens.present(NewPollSource.new.modal(chatInteraction), for: window, morphRegion: morphRegion)
        case let .setup(quiz): LoomScreens.present(NewPollSource.new.modal(chatInteraction, isQuiz: quiz), for: window)
        case let .addOption(id, options): LoomScreens.present(NewPollSource.addOption(messageId: id, existingOptions: options).modal(chatInteraction), for: window, morphRegion: morphRegion)
        }
    }
    hooks.showPollResult = { context, message, option in
        LoomScreens.present("poll.results", context: context, state: ["peerId": .string(String(message.id.peerId.toInt64())), "messageId": .int(Int(message.id.id)), "focus": option.map { .string($0.base64EncodedString()) } ?? .null, "dateSettings": LoomDateSettings.value], window: context.window, onResult: { value in
            if let id = value.asString.flatMap(Int64.init) { PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context.concrete, peerId: PeerId(id)) }
        })
    }
    hooks.showLocationPicker = { LoomScreens.present(LoomScreens.modal("location.picker", context: $0.locationContext, native: ["interaction": $0, "analyticsContext": $0.captureAnalyticsContext()]), for: $0.interactionContext.window, morphRegion: $1) }
    hooks.showLocationSelector = { LoomScreens.present("location.picker", context: $0.locationContext, state: ["destination": "select"], native: ["interaction": $0, "analyticsContext": $2, "select": $1], window: $0.interactionContext.window) }
    hooks.openBrowserTab = { BrowserStateContext.get($0).open(tab: browserTabData($1)) }
    hooks.openBrowserTabWithContext = { BrowserStateContext.get($0).open(tab: browserTabData($1), analyticsContext: $2) }
    hooks.installAttachMenuBot = { installAttachMenuBot(context: $0, peer: $1, analyticsContext: $2, completion: $3) }
    hooks.openJoinChatBotWebView = { openJoinChatBotWebView(context: $0, botId: $1, url: $2, queryId: $3, joinedPeerId: $4, analyticsContext: $5) }
    hooks.setPeerPhoto = setPeerPhotoFromPanel
    hooks.editImage = editImage
    #if DEBUG
    hooks.showFirstGramsModal = { showFirstGramsModal(context: $0, window: $0.window) }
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
    public func sendPickedLocation(_ coordinate: PlatformCoordinate, _ venue: MapVenue?) {
        self.sendLocation(CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude), venue)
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
