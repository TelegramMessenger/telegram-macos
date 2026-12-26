import ApiCredentials
import AppAnalytics
import BusinessUI
import CallsUI
import ChatInputText
import ChatListUI
import ChatModeTypes
import ChatUI
import DataUsageUI
import EntertainmentUI
import FeatureNavigation
import FeatureScreensUI
import Foundation
import FoundationUtils
import HiddenChats
import ImageDecodeXPC
import InAppSettings
import InputDataUI
import LockdownDialogs
import LoomCore
import LoomUI
import NewsUI
import PeerInfoUI
import PlatformServices
import PollResultsUI
import Postbox
import PremiumUI
import PreviewSenderUI
import QrStudioUI
import StarsUI
import StatisticsUI
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
import TelegramMedia
import TelegramMediaImages
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import TranslationLanguages
import UniqueGiftBackground
import WebAppUI

private let renamedDeviceModel = ValuePromise<String?>(nil, ignoreRepeated: true)

public extension HiddenChatsVisibility {
    var readVisibility: LoomTelegramReadVisibility { LoomTelegramReadVisibility(hiddenPeerIds: hiddenPeerIds, isPrivate: isPrivate, isVisible: isVisible) }
}

public extension AppAccountContext {
    func loomTelegramReadBackend(visibility: Signal<HiddenChatsVisibility, NoError>) -> LoomTelegramEngineReadBackend {
        LoomTelegramEngineReadBackend(engine: engine, accountManager: sharedContext.accountManager, visibility: visibility |> map(\.readVisibility))
    }
}

public extension LoomAppDataAccountHooks {
    static func visibility(_ account: Account) -> Signal<LoomTelegramReadVisibility, NoError> { HiddenChatsContext.context(for: account).visibility |> map(\.readVisibility) }

    mutating func connect(_ context: any AppAccountContext) {
        let account = context.account
        connectSettingsPages(context)
        setPages(present: { [weak context] peers, call in context.flatMap { LoomPeerRecords.avatars(call, $0) }?.update(peers) }, openPeer: { [weak context] peerId, call in
            if let context { pushProfile(context, peerId, from: call.ownerScreen, origin: call.ownerScreen?.analyticsContext) }
        }, openMessage: { [weak context] id, _ in context?.openChat(.peer(id.peerId), focus: .init(messageId: id)) }, openURL: { [weak context] in context?.openLink($0, window: AppCall.originWindow($1)) }, share: { [weak context] url, call in
            guard let context, let modal = LoomScreens.modal("share.modal", context: context, state: ["link": .string(url)]) else { return }
            LoomScreens.present(modal, for: AppCall.originWindow(call) ?? context.window)
        }, block: { [weak context] peerId, blocks, _ in if let context { setBlocked(peerId, blocks, context) } })
        discovery = (recent: { [weak context] in context?.visibleRecentlyPeerUsed ?? [] }, avatars: { [weak context] accounts, call in
            guard let context, let avatars = LoomPeerRecords.avatars(call, context) else { return }
            for (other, peer, _) in accounts { avatars.updateAccount(other, peer: peer) }
        }, icon: { TopicIcon.file(title: $0, iconColor: $1, isGeneral: $2) })
        openMiniApp = { [weak context] peer in guard let context else { return false }; BrowserStateContext.get(context).open(tab: .mainapp(bot: peer, source: .generic)); return true }
        createSupergroup = { [weak context] title, call, created in
            guard let context, let screen = call.ownerScreen else { return }
            let nav = context.bindings.rootNavigation(), holder = screen.hostObject("peers.createSupergroup") { MetaDisposable() }
            holder.set((ChatListUI.createSupergroup(with: context, defaultText: title) |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue).start(next: { [weak screen, weak nav] id in if let id, let screen, nav?.previousController === screen { created(id) } }))
        }
        pickPeerPhoto = { [weak context] peerId, call, progress, done, failed in
            guard let context else { return EmptyDisposable }; let d = MetaDisposable(), picked = call.ownerScreen.map { s -> LoomPickedImages in if let p = s.images as? LoomPickedImages { return p }; let p = LoomPickedImages(fallback: s.images); s.images = p; return p }
            FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, canChooseDirectories: false, for: context.window) { [weak context] paths in
                guard let context, let path = paths?.first else { return }; let prep = isolatedImageSignal(URL(fileURLWithPath: path)) |> mapToSignal { $0.map { (putToTemp(image: $0, compress: true) |> map(Optional.some) |> then(.single(nil))) |> take(1) } ?? .single(nil) }
                d.set((prep |> deliverOnMainQueue).start(next: { [weak context] temp in
                    guard let context, let temp else { if let temp { removeFile(at: temp) }; return failed() }
                    let url = URL(fileURLWithPath: temp)
                    isolatedEditorImage(contentsOf: url) { [weak context] image in
                        guard let context, let image else { removeFile(at: temp); return failed() }
                        LoomScreens.open("avatar.editimage", context: context, state: ["avatar": true], native: ["url": url, "image": image], style: .alert, onClose: { removeFile(at: temp) }) { [weak context] result in
                            guard let context, let url = result.fileURL else { return }
                            var key: String?; let clean = { if let k = key { picked?.remove(k); key = nil } }
                            let up = (isolatedImageSignal(url) |> deliverOnMainQueue |> map { img -> TelegramMediaResource in key = img.map { picked?.add($0) } ?? nil; progress(0, key); return LocalFileReferenceMediaResource(localFilePath: url.path, randomId: Int64.random(in: .min ... .max)) } |> castError(UploadPeerPhotoError.self) |> mapToSignal { context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource($0)), mapResourceToAvatarSizes: { mapResourceToAvatarSizes(engine: context.engine, resource: $0, representations: $1) }) })
                            d.set((up |> deliverOnMainQueue).start(next: { if case let .progress(p) = $0 { progress(Double(p), key) } else { clean(); done() } }, error: { _ in clean(); failed() }, completed: { clean(); done() }))
                        }
                    }
                }))
            }; return d
        }
        loginWidget = { [weak context] call in
            let target: LoginWidgetBinding? = call.host() ?? call.ownerScreen?.hostObject("loginWidget")
            return target.map { target in
            let data = target.data
            return (data.subject, data.bot._asPeer(), data.userIdHint, { [weak context] in context?.diceCache.animatedEmojies(for: $0) ?? .single([:]) }, { accounts, event, selected, call in
                guard let view = call.origin as? LoomView else { return }
                let items = accounts.map { account, peer, _ -> ContextMenuItem in
                    let id = String(account.id.int64), item = makeAccountMenuItem(AccountWithInfo(account: account, peer: peer))
                    (item.handler, item.state) = ({ call.send(event, [.string(id)]) }, id == selected ? .on : .off)
                    return item
                }
                view.showMenu(items, event: Platform.current.input.currentEvent.flatMap { $0.hostWindow === view.hostWindow && $0.kind == .mouseUp ? $0 : nil })
            })
        } }
        recommendation = PeerRecommendation.record
        copyPollText = { text, entities in
            if !copyPollTextWithEmoji(text, entities: entities) { Platform.current.pasteboard.copy(text) }
        }
        makePollChart = {
            let charts = StatisticsLoomCharts()
            return { graph in
                guard let graph else { return charts.set("votes", .skeleton(seriesCount: 2)) }
                return charts.update("votes", graph: graph, type: .lines)
            }
        }
        languageCatalog = {
            appearanceSignal |> map { a in
                let lang = a.language, code = lang.primaryLanguage.languageCode
                return LoomLanguageCatalog(current: code, base: lang.baseLanguageCode, rtl: FastSettings.isRightToLeftLanguage([code, lang.baseLanguageCode, lang.pluralizationCode]), translations: Translate.codes.map { ($0.language, $0.code, $0.localizationKey) })
            }
        }
        sessionEnvironment = { combineLatest(appearanceSignal, renamedDeviceModel.get()) |> map { a, n in LoomSessionEnvironment(renamed: n, custom: ApiEnvironment.customDeviceModel, limit: ApiEnvironment.deviceModelMaxLength, monochrome: a.presentation.colors.parent.isMonochrome, language: a.language.languageCode) } }
        renameDevice = { [weak context] name, call in
            ApiEnvironment.customDeviceModel = name
            if let saved = ApiEnvironment.customDeviceModel ?? ApiEnvironment.systemDeviceModel { call.ownerScreen?.afterDisappear = { [weak context] in renamedDeviceModel.set(saved); context?.activeSessionsContext.loadMore() } }
        }
        displayEntities = LoomInputRichText.displayRecords
        textEntities = { text, entities in ChatTextRecords.messageEntities(text, entities) }
        entityRecords = { entities, media in ChatTextRecords.records(entities, associatedMedia: media) }
        confirmClearHistory = { [weak context] peerId, _, done in
            guard let context else { return done(false) }
            let window = context.window, clear = L.peerInfo.confirmClear
            _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { confirmLockdownDestructiveAction(for: window, title: clear, information: $0?._asPeer().compactDisplayTitle ?? "", action: clear, completion: done) })
        }
        countryFlag = emojiFlagForISOCountryCode
        callEntry = CallHistory.entry
        redial = { [weak context] peerId, messageId, conference in
            context.map { CallHistory.redial(context: $0, peerId: peerId, messageId: messageId, conference: conference) } ?? .fail("failed")
        }
        callLogsDirectory = callLogsPath(account: account)
        callIdentities = GroupCallIdentity.records
        newConference = { [weak context] create in
            if let context { showNewCallModal(context: context, create: create) }
        }
        joinConference = { [weak context] info, reference in
            if let context { _ = PhoneCallUIHooks.shared.joinConference(context, info, reference).startStandalone() }
        }
        previewEmojiPack = { [weak context] ref, remove, confirm in
            context?.showStickerPacks([.emoji(ref)], mode: remove ? .groupRemove : .groupSet, confirmed: confirm)
        }
        chooseToneFiles = { [weak context] _, done in
            guard let context else { return done([]) }
            FeatureFilePanelsHooks.filePanel(with: ["m4a"], allowMultiple: false, canChooseDirectories: false, for: context.window) { done($0 ?? []) }
        }
        playSound = { [weak context] resource in if let postbox = context?.account.postbox { SoundEffectPlay.play(postbox: postbox, resource: resource) } }
        soundToggled = { Analytics.shared.send(AnalyticsEvents.settingsChange(.notificationsSound($0 ? .enabled : .disabled))) }
        messagePreview = { [weak context] message in context.map { chatListPreviewText(context: $0, for: message).loomModel() } ?? .null }
        linkEntities = { text, entities in
            let length = text.length
            return LoomInputRichText.displayRecords(ChatTextInputState(inputText: text, selectionRange: length ..< length, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities), associatedMedia: [:])).messageTextEntities())
        }
        businessCategory = { BusinessChatPicker.category($0) }
        members = { [weak context] id, list, limit in
            guard let manager = context?.peerChannelMemberCategoriesContextsManager else { return .complete() }
            return Signal { subscriber in
                var control: PeerChannelMemberCategoryControl?
                var requested: Int?
                let updated: (ChannelMemberListState) -> Void = { state in
                    guard case let .ready(more) = state.loadingState else { return subscriber.putNext((state.list, true, false)) }
                    let fetch = more && state.list.count < limit && requested != state.list.count
                    subscriber.putNext((state.list, fetch, more))
                    guard fetch else { return }
                    requested = state.list.count
                    Queue.mainQueue().async { manager.loadMore(peerId: id, control: control) }
                }
                let (subscription, handle) = switch list {
                case .admins: manager.admins(peerId: id, updated: updated)
                case let .banned(query): query.isEmpty ? manager.banned(peerId: id, updated: updated) : manager.restrictedAndBanned(peerId: id, searchQuery: query, updated: updated)
                case .restricted: manager.restricted(peerId: id, updated: updated)
                }
                control = handle
                return ActionDisposable { control = nil; subscription.dispose() }
            }
        }
        channelMembers = { [weak context] id, call in
            guard let context, let screen = call.ownerScreen else { return .complete() }
            let mgr = context.peerChannelMemberCategoriesContextsManager, box = screen.hostObject("peers.channelMembers.map") { Atomic<[PeerId: RenderedChannelParticipant]>(value: [:]) }, ctrl = screen.hostObject("peers.channelMembers.ctrl") { Atomic<PeerChannelMemberCategoryControl?>(value: nil) }
            return Signal { sub in
                let c = Promise<[RenderedChannelParticipant]?>(nil), r = Promise<[RenderedChannelParticipant]?>(nil)
                let (d1, _) = mgr.contacts(peerId: id, updated: { c.set(.single($0.list)) }), (d2, h) = mgr.recent(peerId: id, updated: { r.set(.single($0.list)) })
                _ = ctrl.swap(h)
                let d3 = combineLatest(c.get(), r.get()).start(next: { c, r in if let c, let r { _ = box.modify { var m = $0; for p in c + r { m[p.peer.id] = p }; return m } }; sub.putNext((c, r)) })
                return ActionDisposable { _ = ctrl.swap(nil); d1.dispose(); d2.dispose(); d3.dispose() }
            }
        }
        analytics = { [weak context] call in
            guard let context else { return { nil } }
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext())
            return { origin.beginPresentation() }
        }
        passcodeForm = PasscodeLoomScreens.form
        hiddenPhrase = { call, phrase, repeated, change, reply in
            guard call.ownerScreen?.screenId == "hiddenchats.phrase" else { return reply("unavailable") }
            updateHiddenSpacePhrase(account: account, phrase: phrase, repeated: repeated, change: change, reply: reply)
        }
        deleteHiddenSpace = { call in
            guard call.ownerScreen?.screenId == "hiddenchats.phrase", HiddenChatsContext.context(for: account).isPrivate else { return }
            HiddenChatsEntry.shared.deleteCurrentSpace?(account)
        }
        savedChatChanged = { [weak context] action, peerId in
            guard let context else { return }
            if action == .unhideSaved {
                let hidden = HiddenChatsContext.context(for: context.account)
                guard hidden.current.privatePeerIds?.contains(peerId) == true else { return }
                _ = hidden.unhide([peerId]).startStandalone()
            } else if action == .deleteSaved { AppActions.perform(.chatCloseDeletedSavedChat, context, peerId.toInt64()) }
        }
        canSend = { $0.canSendMessage($1, threadData: $2) }
        refreshSelection = { [weak context] in context?.updateGlobalPeer() }
        chartData = { let d = try StatisticsLoomCharts.data($0); return LoomAppDataChartData(x: d.x, series: d.series) }
        messageText = { pullText(from: $0).string as String }
        peerPhotos = { [weak context] id in context.map { TelegramUtils.peerPhotos(context: $0, peerId: id) } ?? .single([]) }
        presentAvatarVideo = { video, call in guard let screen = call.ownerScreen else { return }; LoomMediaPlayerLayer.attach(source: video.source, resourceId: video.resource.id.stringRepresentation, makePlayer: { let ref: MediaResourceReference = PeerReference(video.peer).map { .avatar(peer: $0, resource: video.resource) } ?? .standalone(resource: video.resource); let p = MediaPlayer(postbox: account.postbox, userLocation: .peer(video.peer.id), userContentType: .avatar, reference: ref, streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true); p.actionAtEnd = .loop(nil); if let ts = video.startTimestamp { p.seek(timestamp: ts) }; return p }, to: screen, current: screen.layers) { screen.layers = $0 } }
        openStarTransaction = { [weak context] peerId, peer, tx, id, fromElement, call in guard let context, let modal = LoomScreens.modal("stars.transaction", context: context, state: ["fromPeerId": .string(String(peerId.toInt64()))], native: ["peer": peer as Any, "transaction": tx]) else { return }; let view = call.origin as? LoomView; LoomScreens.present(modal, for: view?.handlerWindow ?? context.window, source: fromElement ? (view.map { .element(id, in: $0) } ?? .automatic) : .automatic) }
        storageUsageHost = { [weak context] in context.map(DataUsageLoomScreens.storageUsageHost) }
        communityPreview = { [weak context] m, count, peer in guard let context else { return .null }; return chatListPreviewText(context: context, for: m, messagesCount: count, renderedPeer: EngineRenderedPeer(peer: peer), isPremium: context.isPremium).trimmed().loomModel(icons: true) }
        restrictGiftResaleToStars = { StarsHooks.shared.restrictGiftResaleToStars }
        newsSettings = NewsLoomScreens.settingsBinding
        newsFeed = NewsLoomScreens.feedBinding
        func binding<T: AnyObject, U>(_ name: String, _ read: @escaping (T) -> U) -> (LoomCall) -> U? { { ($0.host() ?? $0.ownerScreen?.hostObject(name) as T?).map(read) } }
        func media<T: AnyObject, U: AnyObject>(_ key: String, _ create: @escaping (T) -> U) -> (LoomCall) -> U? {
            { guard let screen = $0.ownerScreen, let source: T = screen.host() ?? screen.hostObject(key) else { return nil }
              return screen.hostObject(key + ".catalog") { create(source) } }
        }
        let keywords: LoomEmojiWindow.Keywords = { [weak context, engine = context.engine] query, complete in
            context.map { InputSources.shared.searchEmoji(postbox: account.postbox, engine: engine, sharedContext: $0.sharedContext, query: query, completeMatch: complete, checkPrediction: false) } ?? .single([])
        }
        savedDialogs = {
            let dialogs = chatListViewForLocation(chatListLocation: .savedMessagesChats(peerId: account.peerId), location: .Initial(0, nil), filter: nil, account: account)
            return combineLatest(dialogs, HiddenChatsContext.context(for: account).visibility) |> deliverOnPrepareQueue
            |> map { update, visibility in (visibility.apply(to: update.list), visibility.isPrivate, ChatListRowItem.dialogClock) }
        }
        dialogFields = { [weak context] item in
            guard let context else { return [:] }
            return ChatListRowItem.dialogFields(peer: item.renderedPeer.peer?._asPeer(), peerId: item.renderedPeer.peerId, messages: item.messages.map { $0._asMessage() },
                                                renderedPeer: item.renderedPeer, pinned: item.chatListIndex.pinningIndex != nil, muted: item.isMuted, context: context)
        }
        attachments = AttachmentComposer.draft
        downloads = binding("downloads") { (source: DownloadResources) in (source.entries, source.query, source.bind, { $0.file }, source.attributes, source.status, source.perform) }
        communityDialogs = binding("communityDialogs") { (d: ChatListUI.CommunityDialogs) in (d.id, d.feed, d.previous, d.cache, d.message, d.peer, { d.admin }, d.remember, { ChatListRowItem.dialogClock }) }
        chatThemes = binding("themes.chat") { (assets: ChatThemeAssets) in assets.binding(LoomAppDataAccountBackend.chatThemeId) }
        moderation = binding("messages.moderation", \GroupMessageSelection.binding)
        composeRich = binding("messages.composeRich") { (draft: RichMessageDraft) in draft.generate }
        sharedFolder = binding("sharedFolder") { (scope: SharedFolderBinding) in
            var slug: String?, updates: ChatFolderUpdates?, filter: ChatListFilter?
            switch scope.content {
            case let .join(value, _): slug = value
            case let .joinChats(value, _, current): updates = value; filter = current
            case let .remove(current, _, _), let .sharedLinks(current, _): filter = current
            }
            return (scope.peers, slug, updates, filter, scope.managesLinks, scope.changes.get(), scope.link, scope.change, scope.limits, { ChatListUI.peerCanBeSharedInFolder($0) })
        }
        folderLink = binding("folderLink") { (link: FolderLinkBinding) in
            (link.id, link.link, link.included, link.exposed, { ChatListUI.peerCanBeSharedInFolder($0) }, { (link.saved, link.deleted) = ($0, $0 == nil) })
        }
        channelAdminHost = { [weak context] in context.map(ChannelAdminLoomScreens.host) }
        foldersHost = { [weak context] in context.map(SidebarLoomScreens.host) }
        wallpapersHost = { [weak context] in context.map(FeatureLoomScreens.wallpapersHost) }
        giveawayHost = { [weak context] in context.map(BoostLoomScreens.giveawayHost) }
        audioPlaylistHost = { [weak context] in context.map(FeatureLoomScreens.audioPlaylistHost) }
        artwork = media("shareArtwork") { [diceCache = context.diceCache] (surface: QrCard.Session) in LoomShareArtwork(surface.artwork, diceCache.animatedEmojies) }
        stickerBrowser = media("stickerGrid") { (picker: StickerGridMedia) in LoomStickerBrowser(picker.grid, picker.media, keywords) }
        stickerSets = media("stickerMedia") { (picker: StickerSetMedia) in LoomStickerSets(picker.binding) }
        emojiWindow = media("emojiWindow") { (picker: EmojiesLoomSession) in LoomEmojiWindow(picker.binding, keywords) }
        emojiCatalog = media("emojiMedia") { (picker: EmojiMedia) in LoomEmojiCatalog(picker.inputs, picker.actions, keywords) }
        gifMedia = binding("pickerMedia", \PickerMediaSession.binding)
        starInvoice = binding("starInvoice") { (order: StarsUI.StarInvoice) in (order.source, order.fields, order.subscription, order.load, order.merchant, order.bind, order.pay) }
        premiumOrder = binding("premiumGift") { (order: PremiumGiftOrder) in (order.recipients, order.offers, order.begin, order.finish, order.checkout, order.purchase) }
        paidReaction = binding("paidReaction", \PaidReactionTarget.binding)
        crafting = binding("giftCraft", \GiftCraftMedia.binding)
        giftCatalog = binding("giftCatalog", \GiftCatalogAssets.binding)
        giftSale = binding("giftSale", \GiftSaleRequest.listing)
        bid = binding("giftBid") { [weak context] (request: GiftBidRequest) in
            (request.auction, request.gift, request.invoice, request.purchase, request.failure, { [weak context] in context?.starsContext.load(force: true) }, appearanceSignal |> map { [weak context] _ in context?.myPeer })
        }
        shipping = binding("shipping", \CheckoutShippingRequest.binding)
        tokenize = { card, call in
            guard let provider: CheckoutCardProvider = call.ownerScreen?.hostObject("cardProvider") else { return call.fail("failed") }
            let analytics = call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()
            call.complete(analytics.preservingPresentation(provider.tokenize(card)), value: { $0 }, error: CheckoutCardProvider.failure)
        }
        giftCard = { [weak context] call in context.flatMap { GiftCardsLoom.profileCard(images: call.ownerScreen?.images, context: $0) } }
        selectAuction = { auction, call in (call.ownerScreen?.hostObject("giftUpgrade") as GiftUpgradePreview?)?.select(auction) }
        prepareUpgrade = { id, attributes, call in (call.ownerScreen?.hostObject("giftUpgrade") as GiftUpgradePreview?).map { $0.id == id && $0.prepare(attributes) } ?? false }
        presentImages = { images, call in
            guard let screen = call.ownerScreen else { return }
            let media = LoomMediaImages.attached(to: screen, current: screen.images, install: { screen.images = $0 })
            media.update(images.webFiles.mapValues { photo in LoomMediaImages.Item(media: photo, dimensions: photo.dimensions?.size) { starsWebPhoto(account: account, photo: photo, scale: $0) } })
            media.update(images.items.mapValues { reference in
                var cacheMedia = reference.media
                if cacheMedia.imageId == MediaId(namespace: 0, id: 0), let resource = cacheMedia.representations.first?.resource {
                    let cacheId = MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(bitPattern: resource.id.stringRepresentation.persistentHashValue))
                    cacheMedia = TelegramMediaImage(imageId: cacheId, representations: cacheMedia.representations, immediateThumbnailData: cacheMedia.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
                }
                return LoomMediaImages.Item(media: cacheMedia, dimensions: nil, signal: { chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: $0, small: true) })
            })
            if !images.photos.isEmpty { media.update(images.photos.mapValues { ref in LoomMediaImages.Item(media: ref.media, dimensions: ref.media.representations.last?.dimensions.size) { chatMessagePhoto(account: account, imageReference: ref, scale: $0) } }) }
            if !images.files.isEmpty { media.update(images.files.mapValues { ref in LoomMediaImages.Item(media: ref.media, dimensions: ref.media.dimensions?.size) { chatMessageVideo(account: account, fileReference: ref, scale: $0) } }) }
            if !images.secretItems.isEmpty { media.update(images.secretItems.mapValues { ref in LoomMediaImages.Item(media: ref.media, dimensions: ref.media.representations.last?.dimensions.size) { chatSecretPhoto(account: account, imageReference: ref, scale: $0) } }) }
            if !images.secretFiles.isEmpty { media.update(images.secretFiles.mapValues { ref in LoomMediaImages.Item(media: ref.media, dimensions: ref.media.dimensions?.size ?? ref.media.previewRepresentations.last?.dimensions.size) { chatSecretMessageVideo(account: account, fileReference: ref, scale: $0) } }) }
        }
    }
}

private func setBlocked(_ peerId: PeerId, _ block: Bool, _ context: any AppAccountContext) {
    _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { peer in
        guard let peer else { return }
        var target = peer.id
        if case let .secretChat(chat) = peer { target = chat.regularPeerId }
        guard block else {
            _ = context.blockedPeersContext.remove(peerId: target).start()
            return
        }
        LoomAppUI.ask(L.peerInfo.blockText(peer._asPeer().displayTitle), title: L.peerInfo.blockHeader, ok: L.peerInfo.blockOK, for: context.window) { answer in
            guard answer.ok else { return }
            _ = pendingToast(context.blockedPeersContext.add(peerId: target) |> deliverOnMainQueue, for: context.window).start(error: { _ in
                LoomAppUI.info(L.unscoped.unknownError, for: context.window)
            })
        }
    })
}
