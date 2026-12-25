import ApiCredentials
import AppAnalytics
import BusinessUI
import ChatModeTypes
import ChatInputText
import DataUsageUI
import FeatureNavigation
import Foundation
import HiddenChats
import InAppSettings
import InputDataUI
import LockdownDialogs
import LoomCore
import LoomUI
import PlatformServices
import PollResultsUI
import Postbox
import StatisticsUI
import SwiftSignalKit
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

private let renamedDeviceModel = ValuePromise<String?>(nil, ignoreRepeated: true)

public extension HiddenChatsVisibility {
    var readVisibility: LoomTelegramReadVisibility { LoomTelegramReadVisibility(hiddenPeerIds: hiddenPeerIds, isPrivate: isPrivate, isVisible: isVisible) }
}

public extension LoomAppDataAccountHooks {
    static func visibility(_ account: Account) -> Signal<LoomTelegramReadVisibility, NoError> { HiddenChatsContext.context(for: account).visibility |> map(\.readVisibility) }

    mutating func connect(_ context: any AppAccountContext) {
        let account = context.account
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
        previewEmojiPack = { [weak context] ref, remove, confirm in
            context?.showStickerPacks([.emoji(ref)], mode: remove ? .groupRemove : .groupSet, confirmed: confirm)
        }
        chooseToneFiles = { [weak context] _, done in
            guard let context else { return done([]) }
            FeatureFilePanelsHooks.filePanel(with: ["m4a"], allowMultiple: false, canChooseDirectories: false, for: context.window) { done($0 ?? []) }
        }
        playSound = { [weak context] resource in if let postbox = context?.account.postbox { SoundEffectPlay.play(postbox: postbox, resource: resource) } }
        soundToggled = { Analytics.shared.send(AnalyticsEvents.settingsChange(.notificationsSound($0 ? .enabled : .disabled))) }
        messagePreview = { chatListPreviewText(account: account, for: $0).loomModel() }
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
        communityPreview = { [weak context] m, count, peer in guard let context else { return .null }; return chatListPreviewText(account: context.account, for: m, messagesCount: count, renderedPeer: EngineRenderedPeer(peer: peer), isPremium: context.isPremium).trimmed().loomModel(icons: true) }
    }
}
