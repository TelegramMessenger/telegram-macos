import AppAnalytics
import ChatInputText
import ChatListUI
import ChatUI
import HiddenChats
import InputDataUI
import LockdownDialogs
import LoomCore
import LoomUI
import Postbox
import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramScreenBackend
import TelegramUtils
import WebAppUI

public extension HiddenChatsVisibility {
    var readVisibility: LoomTelegramReadVisibility { LoomTelegramReadVisibility(hiddenPeerIds: hiddenPeerIds, isPrivate: isPrivate, isVisible: isVisible) }
}

public extension AppAccountContext {
    func loomTelegramReads(_ chats: HiddenChatsContext) -> () -> LoomTelegramEngineReadBackend? {
        let cursors = SearchCursorStore(), visibility = chats.visibility |> map(\.readVisibility)
        return { [weak self] in self.map { LoomTelegramEngineReadBackend(engine: $0.engine, accountManager: $0.sharedContext.accountManager, visibility: visibility, searchCursors: cursors) } }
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
            ChatListUI.createSupergroup(with: context, defaultText: title) { [weak screen, weak nav = context.bindings.rootNavigation()] id in if let screen, nav?.previousController === screen { created(id) } }
        }
        textEntities = { text, entities in ChatTextRecords.messageEntities(text, entities) }
        entityRecords = { entities, media in ChatTextRecords.records(entities, associatedMedia: media) }
        confirmClearHistory = { [weak context] peerId, _, done in
            guard let context else { return done(false) }
            let window = context.window, clear = L.peerInfo.confirmClear
            _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { confirmLockdownDestructiveAction(for: window, title: clear, information: $0?._asPeer().compactDisplayTitle ?? "", action: clear, completion: done) })
        }
        previewEmojiPack = { [weak context] ref, remove, confirm in
            context?.showStickerPacks([.emoji(ref)], mode: remove ? .groupRemove : .groupSet, confirmed: confirm)
        }
        linkEntities = { text, entities in
            let length = text.length
            return LoomInputRichText.displayRecords(ChatTextInputState(inputText: text, selectionRange: length ..< length, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities))).messageTextEntities())
        }
        members = { [weak context] in context?.peerChannelMemberCategoriesContextsManager.members($0, $1, $2) ?? .complete() }
        analytics = { [weak context] call in
            guard let context else { return { nil } }
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext())
            return { origin.beginPresentation() }
        }
        hiddenPhrase = { call, phrase, repeated, change, reply in
            guard call.ownerScreen?.screenId == "hiddenchats.phrase" else { return reply("unavailable") }
            updateHiddenSpacePhrase(account: account, phrase: phrase, repeated: repeated, change: change, reply: reply)
        }
        deleteHiddenSpace = { call in
            guard call.ownerScreen?.screenId == "hiddenchats.phrase", HiddenChatsContext.context(for: account).isPrivate else { return }
            HiddenChatsEntry.shared.deleteCurrentSpace?(account)
        }
        restrictGiftResaleToStars = { StarGift.UniqueGift.resaleOnlyForStars }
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
            _ = context.setBlocked(target, false).start()
            return
        }
        LoomAppUI.ask(L.peerInfo.blockText(peer._asPeer().displayTitle), title: L.peerInfo.blockHeader, ok: L.peerInfo.blockOK, for: context.window) { answer in
            guard answer.ok else { return }
            _ = pendingToast(context.setBlocked(target), for: context.window).start()
        }
    })
}
