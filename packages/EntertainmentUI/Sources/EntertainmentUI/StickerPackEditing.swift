import Cocoa
import AppAnalytics
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import FeatureNavigation
import InputDataUI
import ChatModeTypes

let stickerPackMaxStickers = 120
private let stickerPackDefaultEmoji = "🫥"

func isOwnStickerPack(_ info: StickerPackCollectionInfo) -> Bool {
    return info.id.namespace == Namespaces.ItemCollection.CloudStickerPacks && info.flags.contains(.isCreator) && !info.flags.contains(.isEmoji)
}

func importSticker(_ image: EntertainmentStickerImage, emojis: [String] = []) -> ImportSticker {
    let resource = LocalFileReferenceMediaResource(localFilePath: image.url.path, randomId: Int64.random(in: Int64.min ... Int64.max), isUniquelyReferencedTemporaryFile: true)
    return ImportSticker(resource: .standalone(resource: resource), emojis: emojis.isEmpty ? [stickerPackDefaultEmoji] : emojis, dimensions: image.dimensions, duration: nil, mimeType: "image/webp", keywords: "")
}

func importSticker(existing file: TelegramMediaFile) -> ImportSticker {
    let reference: FileMediaReference
    if let stickerReference = file.stickerReference {
        reference = .stickerPack(stickerPack: stickerReference, media: file)
    } else {
        reference = .standalone(media: file)
    }
    let emoji = file.stickerText.flatMap { $0.isEmpty ? nil : $0 } ?? stickerPackDefaultEmoji
    return ImportSticker(resource: reference.resourceReference(file.resource), emojis: [emoji], dimensions: file.dimensions ?? PixelDimensions(width: 512, height: 512), duration: file.isVideoSticker ? file.videoDuration : nil, mimeType: file.mimeType, keywords: "")
}

private func stickerFile(_ resource: TelegramMediaResource, image: EntertainmentStickerImage) -> TelegramMediaFile {
    let fileId: MediaId
    if let resource = resource as? CloudDocumentMediaResource {
        fileId = MediaId(namespace: Namespaces.Media.CloudFile, id: resource.fileId)
    } else {
        fileId = MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max))
    }
    return TelegramMediaFile(fileId: fileId, partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.FileName(fileName: "sticker.webp"), .Sticker(displayText: stickerPackDefaultEmoji, packReference: nil, maskData: nil), .ImageSize(size: image.dimensions)], alternativeRepresentations: [])
}

private func uploadedStickerFile(context: any AccountContextProtocol, image: EntertainmentStickerImage) -> Signal<TelegramMediaFile?, NoError> {
    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
    |> castError(UploadStickerError.self)
    |> mapToSignal { peer -> Signal<UploadStickerStatus, UploadStickerError> in
        guard let peer = peer else {
            return .fail(.generic)
        }
        let resource = LocalFileReferenceMediaResource(localFilePath: image.url.path, randomId: Int64.random(in: Int64.min ... Int64.max), isUniquelyReferencedTemporaryFile: true)
        return context.engine.stickers.uploadSticker(peer: peer, resource: EngineMediaResource(resource), thumbnail: nil, alt: stickerPackDefaultEmoji, dimensions: image.dimensions, duration: nil, mimeType: "image/webp")
    }
    |> map { status -> TelegramMediaFile? in
        if case let .complete(resource, _) = status, let resource = resource._asResource() as? TelegramMediaResource {
            return stickerFile(resource, image: image)
        }
        return nil
    }
    |> filter { $0 != nil }
    |> take(1)
    |> `catch` { _ -> Signal<TelegramMediaFile?, NoError> in
        return .single(nil)
    }
}

func showAddedToStickerPack(context: any AccountContextProtocol, info: StickerPackCollectionInfo, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    let controller = StickerPackPreviewModalController(context, peerId: nil, references: [.stickers(.id(id: info.id.id, accessHash: info.accessHash))], analyticsContext: analyticsContext)
    guard let controller else { return }
    controller.analyticsContext = analyticsContext
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        presentation.end()
    }
    showModal(with: controller, for: context.window)
    showModalText(for: context.window, text: L.stickerPack.editingStickerAdded(info.title))
}

private func addStickerToFavorites(context: any AccountContextProtocol, image: EntertainmentStickerImage, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?, done: @escaping () -> Void) {
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let submission = journey?.beginSubmission()
    let signal = uploadedStickerFile(context: context, image: image)
    |> mapToSignal { file -> Signal<SavedStickerUpdateResult?, NoError> in
        guard let file = file else {
            return .single(nil)
        }
        return context.engine.stickers.saveStickerWithResult(file: file)
        |> map(Optional.init)
        |> `catch` { _ -> Signal<SavedStickerUpdateResult?, NoError> in
            return .single(nil)
        }
    }
    |> deliverOnMainQueue

    _ = analyticsContext.preservingPresentation(showModalProgress(signal: signal, for: context.window)).start(next: { result in
        if let result = result {
            submission?.complete { result.locallyApplied ? .accepted : nil }
        }
        switch result?.result {
        case .some(.generic):
            done()
            showModalText(for: context.window, text: L.chat.contextStickerAddedToFavorites)
        case .some(.limitExceeded):
            done()
            showModalText(for: context.window, text: L.chat.contextFavoriteStickersLimitInfo("\(context.premiumLimits.stickers_faved_limit_premium)"), title: L.chat.contextFavoriteStickersLimitTitle, callback: { _ in
                FeatureNavigationAppActions.showPremiumLimitObserved(context, .faveStickers, analyticsContext: analyticsContext)
            })
        case .none:
            submission?.complete { .retryableFailure(.requestFailed) }
            showModalText(for: context.window, text: L.unscoped.unknownError)
        }
    }, completed: {
        submission?.end()
    })
}

private func createStickerPack(context: any AccountContextProtocol, title: String, image: EntertainmentStickerImage, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?, done: @escaping () -> Void) {
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let submission = journey?.beginSubmission()
    let signal = context.engine.stickers.createStickerSet(title: title, shortName: "", stickers: [importSticker(image)], thumbnail: nil, type: .stickers(content: .image), software: nil)
    |> map { status -> StickerPackCollectionInfo? in
        if case let .complete(info, _) = status {
            return info
        }
        return nil
    }
    |> filter { $0 != nil }
    |> take(1)
    |> `catch` { _ -> Signal<StickerPackCollectionInfo?, NoError> in
        return .single(nil)
    }
    |> deliverOnMainQueue

    _ = analyticsContext.preservingPresentation(showModalProgress(signal: signal, for: context.window)).start(next: { info in
        if let info = info {
            submission?.complete { .accepted }
            done()
            showAddedToStickerPack(context: context, info: info, analyticsContext: analyticsContext)
        } else {
            submission?.complete { .retryableFailure(.requestFailed) }
            showModalText(for: context.window, text: L.unscoped.unknownError)
        }
    }, completed: {
        submission?.end()
    })
}

private func addStickerToPack(context: any AccountContextProtocol, info: StickerPackCollectionInfo, image: EntertainmentStickerImage, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?, done: @escaping () -> Void) {
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let submission = journey?.beginSubmission()
    let signal = context.engine.stickers.addStickerToStickerSet(packReference: .id(id: info.id.id, accessHash: info.accessHash), sticker: importSticker(image))
    |> deliverOnMainQueue
    _ = analyticsContext.preservingPresentation(showModalProgress(signal: signal, for: context.window)).start(next: { accepted in
        submission?.complete { accepted ? .accepted : .retryableFailure(.requestFailed) }
    }, error: { _ in
        submission?.complete { .retryableFailure(.requestFailed) }
        showModalText(for: context.window, text: L.unscoped.unknownError)
    }, completed: {
        submission?.end()
        done()
        showAddedToStickerPack(context: context, info: info, analyticsContext: analyticsContext)
    })
}

func showNewStickerPackTitle(context: any AccountContextProtocol, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?, apply: @escaping (String) -> Void) {
    if let controller = StickerPackTitleController(context: context, title: L.stickerPack.editingNewSet, renaming: false, value: "", analyticsContext: analyticsContext, journey: journey, apply: apply) {
        showModal(with: controller, for: context.window)
    }
}

func presentCreateSticker(context: any AccountContextProtocol, chatInteraction: (any ChatInteractionProtocol)?, analyticsContext: AnalyticsContext) {
    let journey = AnalyticsStickerJourney(context: analyticsContext, entry: .composerCreate, source: .chatInputStickers)
    let myPacks = Atomic<[StickerPackCollectionInfo]>(value: [])
    _ = context.engine.stickers.getMyStickerSets().start(next: { sets in
        _ = myPacks.swap(sets.map { $0.0 }.filter { $0.id.namespace == Namespaces.ItemCollection.CloudStickerPacks && !$0.flags.contains(.isEmoji) })
    })

    EntertainmentAppActions.makeStickerImageObserved(context, context.window, analyticsContext: analyticsContext, journey: journey, doneMenu: { image, close in
        var items: [ContextMenuItem] = []
        if let chatInteraction = chatInteraction {
            items.append(ContextMenuItem(L.stickerPack.editingSendSticker, handler: {
                journey.chooseDestination(.send)
                let request = journey.prepareSend()
                let presentation = analyticsContext.beginPresentation()
                defer { withExtendedLifetime(presentation) {} }
                close()
                EntertainmentUIHooks.shared.sendCreatedStickerObserved(chatInteraction, file: stickerFile(LocalFileReferenceMediaResource(localFilePath: image.url.path, randomId: Int64.random(in: Int64.min ... Int64.max), isUniquelyReferencedTemporaryFile: true), image: image), analyticsContext: analyticsContext, request: request)
            }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_send_now")))
        }
        items.append(ContextMenuItem(L.chat.contextAddFavoriteSticker, handler: {
            journey.chooseDestination(.favorites)
            addStickerToFavorites(context: context, image: image, analyticsContext: analyticsContext, journey: journey, done: close)
        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_add_to_favorites")))

        let packs = ContextMenu()
        packs.addItem(ContextMenuItem(L.stickerPack.editingNewSet, handler: {
            journey.chooseDestination(.newPack)
            showNewStickerPackTitle(context: context, analyticsContext: analyticsContext, journey: journey, apply: { title in
                createStickerPack(context: context, title: title, image: image, analyticsContext: analyticsContext, journey: journey, done: close)
            })
        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_plus")))
        let available = myPacks.with { $0 }
        if !available.isEmpty {
            packs.addItem(ContextSeparatorItem())
        }
        for info in available {
            packs.addItem(ContextMenuItem(info.title, handler: {
                journey.chooseDestination(.existingPack)
                if Int(info.count) >= stickerPackMaxStickers {
                    journey.blocked(.packLimit)
                    showModalText(for: context.window, text: L.stickerPack.editingSetFull)
                } else {
                    addStickerToPack(context: context, info: info, image: image, analyticsContext: analyticsContext, journey: journey, done: close)
                }
            }))
        }
        let addToPack = ContextMenuItem(L.stickerPack.editingAddToSet, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_add"))
        addToPack.submenu = packs
        items.append(addToPack)

        return items
    }, completion: { _ in })
}

func showExistingStickerPicker<Context: AccountContextProtocol>(context: Context, control: Control, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney? = nil, picked: @escaping (TelegramMediaFile) -> Void) {
    guard let chatInteraction = AppActions.perform(.entertainmentMakeChatInteraction, context, context.peerId) else { return }
    let interactions = EntertainmentInteractions(.stickers, peerId: context.peerId)
    let chat = StickersPanelChat()
    chat.update(interactions: interactions, chatInteraction: chatInteraction)
    guard let controller = StickersPanelController(context, mode: .intro, chat: chat) else { return }
    let presentation = analyticsContext.beginPresentation()
    controller.analyticsContext = analyticsContext
    controller.onDeinit = {
        journey?.endInteraction()
        presentation.end()
    }
    interactions.sendSticker = { [weak controller] file, _, _, _ in
        _ = chatInteraction
        journey?.existingStickerSelected()
        picked(file)
        controller?.closePopover()
    }
    showPopover(for: control, with: controller, edge: .maxY, static: true)
}
