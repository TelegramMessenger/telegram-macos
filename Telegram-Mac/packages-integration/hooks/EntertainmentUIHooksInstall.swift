import ImageDecodeXPC
import Cocoa
import AppAnalytics
import InputView
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramMediaUtils
import ChatModeTypes
import ChatUI
import ChannelSettingsUI
import EntertainmentUI
import EmojiData
import ForumSettingsUI
import ImageCanvasUI
import InputDataUI
import TextRecognizing
import FilePanels
import PremiumStatusViews
import PreviewSenderUI

private func makeWholeStickerImage(_ image: CGImage) -> Signal<EntertainmentStickerImage?, NoError> {
    return Signal { subscriber in
        var result: EntertainmentStickerImage?
        if let (data, size) = stickerWebP(from: image) {
            let url = URL(fileURLWithPath: NSTemporaryDirectory() + "sticker_\(Int64.random(in: 0 ... Int64.max)).webp")
            if (try? data.write(to: url)) != nil {
                result = EntertainmentStickerImage(url: url, dimensions: PixelDimensions(width: Int32(size.width), height: Int32(size.height)))
            }
        }
        subscriber.putNext(result)
        subscriber.putCompletion()
        return EmptyDisposable
    }
    |> runOn(.concurrentDefaultQueue())
    |> deliverOnMainQueue
}

func presentStickerImageEditor(context: any AccountContextProtocol, window: Window, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney? = nil, doneMenu: ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, completion: @escaping (EntertainmentStickerImage) -> Void) {
    let presentation = analyticsContext.beginPresentation()
    filePanel(with: photoExts + ["webp"], allowMultiple: false, for: window, presentation: filePanelPresentation(analyticsContext), cancelled: { journey?.cancel() }, completion: { paths in
        defer { withExtendedLifetime(presentation) {} }
        guard let paths else {
            journey?.discard()
            return
        }
        guard let path = paths.first else { journey?.fail(.imageUnreadable); return }
        isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
            guard let image = image?._cgImage else {
                journey?.fail(.imageUnreadable)
                return
            }
            journey?.imageSelected()
            if #available(macOS 14.0, *) {
                let stickerImage: (URL, CGSize) -> EntertainmentStickerImage = { url, size in
                    return EntertainmentStickerImage(url: url, dimensions: PixelDimensions(width: Int32(size.width), height: Int32(size.height)))
                }
                let menu: ((URL, CGSize, @escaping () -> Void) -> [ContextMenuItem])? = doneMenu.map { doneMenu in
                    return { url, size, close in
                        return doneMenu(stickerImage(url, size), close)
                    }
                }
                guard let controller = EditImageCutoutLoomController(
                    context: context, window: window, image: image, allowsWholeImage: true, doneMenu: menu,
                    completion: { url, size in completion(stickerImage(url, size)) },
                    onPresented: { journey?.editorShown() },
                    onCancelled: { journey?.cancel() },
                    onOutputPrepared: { cutout in journey?.editorApplied(mode: cutout ? .cutout : .wholeImage) },
                    onPreparationFailed: { journey?.blocked(.preparation) }
                ) else {
                    journey?.fail(.preparation)
                    presentation.end()
                    return
                }
                controller.screen.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = {
                    onDeinit?()
                    journey?.endEditor()
                    presentation.end()
                }
                showModal(with: controller, for: window, animationType: .scaleCenter)
            } else {
                _ = analyticsContext.preservingPresentation(makeWholeStickerImage(image)).start(next: { result in
                    if let result = result {
                        journey?.preparedWithoutEditor()
                        completion(result)
                    } else {
                        journey?.fail(.preparation)
                    }
                })
            }
        }
    })
}

func installEntertainmentUIHooks() {
    var hooks = EntertainmentUIHooks(makePreviewSender: { file, chatInteraction in
        return PreviewSenderController(appFile: file, chatInteraction: chatInteraction as! ChatInteraction)
    }, makeTopicIconFile: { title, iconColor, isGeneral in
        return ChatInterfaceHooks.shared.makeTopicIconFile(title, iconColor, isGeneral)
    }, previewViewType: { kind in
        switch kind {
        case .gif:
            return GifPreviewModalView.self
        case .animatedSticker:
            return AnimatedStickerPreviewModalView.self
        case .sticker:
            return StickerPreviewModalView.self
        }
    }, launchSendFlight: { chatInteraction, view, rect, sourceLayer, mediaId in
        let player = (view as? GIFContainerView)?.player
        let snapshot = player?.image ?? player?.imageHolder
        guard let chatInteraction = chatInteraction as? ChatInteraction,
              let source = ChatMediaSendFlightSource(view: view, rect: rect, snapshot: snapshot, sourceLayer: sourceLayer) else {
            return
        }
        chatInteraction.mediaSendFlight?.launch(source, mediaId: mediaId)
    })
    hooks.appendPackEmojiWithContext = { interaction, text, analyticsContext in
        if let interaction = interaction as? ChatInteraction {
            interaction.appendTextObserved(text, analyticsContext: analyticsContext)
        } else {
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            _ = interaction.appendText(chatInputTextExcludingAnalytics(text), selectedRange: nil)
        }
    }
    hooks.sendPackStickerWithContext = { interaction, file, silent, scheduled, analyticsContext in
        if let interaction = interaction as? ChatInteraction {
            interaction.sendAppFileObserved(file, silent, nil, scheduled, nil, nil, nil, analyticsContext: analyticsContext)
        } else {
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            interaction.sendFile(file, silent: silent, query: nil, scheduled: scheduled, collectionId: nil)
        }
    }
    hooks.sendCreatedStickerWithAnalytics = { interaction, file, analyticsContext, request in
        if let interaction = interaction as? ChatInteraction, let send = interaction.sendCreatedStickerWithAnalytics {
            send(file, analyticsContext, request)
        } else {
            request?.end()
            let presentation = analyticsContext.beginPresentation()
            withExtendedLifetime(presentation) {
                interaction.sendFile(file, silent: false, query: nil, scheduled: false, collectionId: nil)
            }
        }
    }
    hooks.emojiPanelCategories = {
        return EmojiPanelStore.shared.panel().categories
    }
    hooks.makeStickerPremiumPreview = { account in
        StickerPremiumPreview(account: account)
    }
    hooks.makeStarsEffectLayer = { color, effectSize, frame in
        let starsLayer = StarsEffectLayer()
        starsLayer.frame = frame
        starsLayer.update(color: color, size: effectSize)
        return starsLayer
    }
    EntertainmentUIHooks.install(hooks)
    AppActions.register(.forumMakeTopicEmojiPicker) { context, input in
        let (peerId, onPick) = input
        let panel = EmojiesPanel()
        guard let emojis = EmojiesController(context, mode: .forumTopic, panel: panel) else { return nil }
        emojis._frameRect = NSMakeRect(0, 0, context.bindings.rootNavigation().frame.width - 40, 250)
        emojis.loadViewIfNeeded()
        let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
        interactions.sendAnimatedEmoji = { sticker, _, _, _, fromRect in
            onPick(sticker, fromRect)
        }
        guard let chatInteraction = AppActions.perform(.entertainmentMakeChatInteraction, context, peerId) else { return nil }
        panel.update(with: interactions, chatInteraction: chatInteraction)
        return ForumTopicEmojiPicker(controller: emojis, selectLetter: { title, color in
            _ = interactions
            panel.setExternalForumTitle(title, iconColor: color, selectedItem: nil)
        }, selectEmoji: { fileId in
            _ = interactions
            panel.setSelectedItem(.init(source: .custom(fileId), type: .normal))
        })
    }
    AppActions.register(.channelSettingsMakeReactionsEmojiPicker) { context, input in
        let (peerId, initialIds, onPick) = input
        let panel = EmojiesPanel()
        panel.setSelectedItems(initialIds.map { .init(source: .custom($0), type: .normal) })
        guard let created = EmojiesController(context, mode: .channelReactions, panel: panel) else { return nil }
        let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
        interactions.sendAnimatedEmoji = { sticker, _, _, _, _ in
            onPick(sticker)
        }
        panel.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(peerId), context: context))
        return ChannelReactionsEmojiPicker(controller: created, setSelectedIds: { ids in
            _ = interactions
            panel.setSelectedItems(ids.map { .init(source: .custom($0), type: .normal) })
        })
    }
    AppActions.register(.channelSettingsMakeEmojiPackPreviewModal) { context, input in
        let (reference, remove, onAdd) = input
        let references: [StickerPackPreviewSource] = [.emoji(reference)]
        return StickerPackPreviewModalController(context, peerId: nil, references: references, onAdd: onAdd, source: remove ? .removeGroupEmojiPack : .installGroupEmojiPack)
    }
}
