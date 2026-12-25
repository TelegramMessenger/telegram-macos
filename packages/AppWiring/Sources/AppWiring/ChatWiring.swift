import AppAnalytics
import AvatarEditorUI
import ChatCore
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ChatUI
import EntertainmentUI
import FeatureNavigation
import FeatureScreensUI
import Foundation
import GalleryUI
import ImageCanvasUI
import ImageDecodeXPC
import InAppSettings
import InputDataUI
import InputView
import LoomCore
import LoomUI
import PeerModerationUI
import PlatformServices
import PollResultsUI
import Postbox
import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramUtils
import WebAppUI

extension AppHooks {
    static func connectPages(_ hooks: inout ChatNavigationHooks) {
        hooks.showGiftTransaction = { LoomScreens.present("stars.transaction", context: $0, state: ["fromPeerId": .string(String($0.peerId.toInt64()))], native: ["peer": $1 as Any, "transaction": $2, "purpose": starTransactionPurpose($3), "reference": $4 as Any], window: $0.window) }
        hooks.showCollectibleGift = { LoomScreens.present(LoomScreens.modal("stars.gift.nft", context: $0, state: ["acceptsOnchainGift": .bool($4)], native: ["gift": StarGift.unique($1), "source": StarGiftNftSource.quickLook(nil, $1), "transaction": $2, "purpose": $3.map(starTransactionPurpose) as Any]), for: $0.window, morphRegion: $5) }
        hooks.showDateSelector = showChatDateSelector
        hooks.applyExternalProxy = applyExternalProxy(_:accountManager:)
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
        hooks.roundToStandardQuality = roundToStandardQuality(size:)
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
                if let id = value.asString.flatMap(Int64.init) { context.openProfile(PeerId(id)) }
            })
        }
        hooks.openBrowserTab = { BrowserStateContext.get($0).open(tab: browserTabData($1)) }
        hooks.openBrowserTabWithContext = { BrowserStateContext.get($0).open(tab: browserTabData($1), analyticsContext: $2) }
        hooks.setPeerPhoto = setPeerPhotoFromPanel
        hooks.editImage = editImage
    }

    static var moderation: PeerModerationHooks {
        var hooks = PeerModerationHooks()
        hooks.makeTagPreviewItem = { width, context, peer, tag, rankType, previewMessage, presentation, getGradientOffsetRect in
            let groupPeerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0))
            let groupPeer = TelegramGroup(id: groupPeerId, title: "", photo: [], participantCount: 0, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)

            let chatInteraction = ChatInteraction(chatLocation: .peer(groupPeerId), context: context, isLogInteraction: true, disableSelectAbility: true)
            chatInteraction.inheritedAnalyticsContext = Analytics.shared.unresolvedContext()
            chatInteraction.isMemberTagPreview = true
            chatInteraction.getGradientOffsetRect = getGradientOffsetRect

            let fromUser = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(peer.id.id._internalGetInt64Value() % 7 * 100)), accessHash: nil, firstName: peer.compactDisplayTitle, lastName: "", username: nil, phone: nil, photo: peer.profileImageRepresentations, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: peer.emojiStatus, usernames: [], storiesHidden: nil, nameColor: peer.nameColor, backgroundEmojiId: peer.backgroundEmojiId, profileColor: peer.profileColor, profileBackgroundEmojiId: peer.profileBackgroundEmojiId, subscriberCount: nil, verificationIconFileId: nil)

            let rank = tag.isEmpty ? nil : tag
            let badgeType: AdminBadgeType = switch rankType {
            case .none: .none
            case .admin: .admin
            case .owner: .owner
            }
            let message = Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: groupPeerId, namespace: 0, id: 0), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: 60 * 22 + 60 * 60 * 18, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser, text: previewMessage, attributes: [], media: [], peers: SimpleDictionary([fromUser.id: fromUser, groupPeerId: groupPeer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

            let entry: ChatHistoryEntry = .MessageEntry(message, MessageIndex(message), true, presentation.bubbled ? .bubble : .list, .Full(rank: rank, rankType: rank != nil ? badgeType : .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))

            return ChatMessagePreview.makeRow(CGSize(width: width + 40, height: 0), entry: entry, interaction: chatInteraction, presentation: presentation)
        }
        return hooks
    }
}

private func starTransactionPurpose(_ purpose: ChatGiftTransactionPurpose) -> Star_TransactionPurpose {
    switch purpose {
    case .payment: return .payment
    case .gift: return .gift
    case .tonGift: return .tonGift
    case let .starGift(details):
        return .starGift(gift: details.gift, convertStars: details.convertStars, text: details.text, entities: details.entities, nameHidden: details.nameHidden, savedToProfile: details.savedToProfile,
                         converted: details.converted, fromProfile: false, upgraded: details.upgraded, prepaidUpgradeHash: nil, transferStars: details.transferStars, canExportDate: details.canExportDate,
                         reference: details.reference, sender: details.sender, saverId: details.saverId, canTransferDate: details.canTransferDate, canResaleDate: details.canResaleDate,
                         dropOriginalDetailsStars: details.dropOriginalDetailsStars, canUpgrade: details.canUpgrade, number: details.number, isRefunded: details.isRefunded, canCraftAt: details.canCraftAt,
                         craftChancePermille: details.craftChancePermille, upgradeStars: details.upgradeStars)
    }
}

private func showChatDateSelector(context: any AccountContextProtocol, defaultDate: Date?, repeatPeriod: Int32?, mode: ChatDateSelectorMode, selectedAt: @escaping (Date, Int32?) -> Void, infoText: String?, analyticsContext: AnalyticsContext) {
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

public func avatarPhotoResource(_ path: String) -> EngineMediaResource {
    EngineMediaResource(LocalFileReferenceMediaResource(localFilePath: path, randomId: Int64.random(in: .min ... .max)))
}

public func uploadAvatarPhoto(context: any AccountContextProtocol, peerId: PeerId?, path: String) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
    let resource = avatarPhotoResource(path)
    let sizes: (EngineMediaResource, [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> = { mapResourceToAvatarSizes(engine: context.engine, resource: $0, representations: $1) }
    if let peerId {
        return context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: resource), mapResourceToAvatarSizes: sizes)
    }
    return context.engine.accountData.updateAccountPhoto(resource: resource, videoResource: nil, videoStartTimestamp: nil, markup: nil, mapResourceToAvatarSizes: sizes)
}

private func editAvatar(context: any AccountContextProtocol, peerId: PeerId?, path: String, image: ImageDecodeImage?) {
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
                        EngineMediaResource(LocalFileReferenceMediaResource(localFilePath: path, randomId: Int64.random(in: .min ... .max), isUniquelyReferencedTemporaryFile: true))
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
    FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + FeatureFilePanelsHooks.videoExts, allowMultiple: false, for: context.window, completion: { paths in
        guard let path = paths?.first else { return }
        isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
            editAvatar(context: context, peerId: peerId, path: path, image: image)
        }
    })
}

private func reportSponsoredAd(context: any AccountContextProtocol, opaqueId: Data, removeAd: @escaping () -> Void, window: PlatformWindow, finished: @escaping () -> Void) {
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
            context.showPremium(.no_ads, features: true, in: window)
        }
    })
}

private func showNewTodoModal(chatInteraction: ChatInteraction, source: ChatTodoSource, window: PlatformWindow, morphRegion: (() -> ModalMorphRegion?)?) {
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
    let decoded = Signal<ImageDecodeImage?, NoError> { subscriber in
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
