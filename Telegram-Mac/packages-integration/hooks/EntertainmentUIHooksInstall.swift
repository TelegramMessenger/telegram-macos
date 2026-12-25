import Foundation
import FeatureNavigation
import LoomUI
import PlatformServices
import ImageDecodeXPC
import AppAnalytics
import TelegramTheme
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatUI
import ChannelSettingsUI
import EntertainmentUI
import TelegramHelpers

import ImageCanvasUI
import InputDataUI
import OnDeviceSpeech
import FeatureScreensUI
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

func presentStickerImageEditor(context: any AccountContextProtocol, window: HandlerWindow, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney? = nil, doneMenu: ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, completion: @escaping (EntertainmentStickerImage) -> Void) {
    let presentation = analyticsContext.beginPresentation()
    FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + ["webp"], allowMultiple: false, for: window, analyticsContext: analyticsContext, cancelled: { journey?.cancel() }, completion: { paths in
        defer { withExtendedLifetime(presentation) {} }
        guard let paths else {
            journey?.discard()
            return
        }
        guard let path = paths.first else { journey?.fail(.imageUnreadable); return }
        isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
            guard let image else {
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
                let cutout = ImageCutout(image, window: window) { completion(stickerImage($0, $1)) }
                cutout.doneMenu = menu
                cutout.presented = { journey?.editorShown() }
                cutout.cancelled = { journey?.cancel() }
                cutout.prepared = { journey?.editorApplied(mode: $0 ? .cutout : .wholeImage) }
                cutout.failed = { journey?.blocked(.preparation) }
                guard let controller = LoomScreens.modal("imagecanvas.cutout", context: context, state: ["allowsWholeImage": true], native: ["cutout": cutout]) else {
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
                LoomScreens.present(controller, for: window, style: .alert)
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
    var hooks = EntertainmentUIHooks(launchSendFlight: { chatInteraction, host, rect, sourceLayer, mediaId in
        guard let flight = (chatInteraction as? ChatInteraction)?.mediaSendFlight, let view = host.appKitView,
              let source = ChatMediaSendFlightSource(view: view, rect: rect, sourceLayer: sourceLayer?.appKitLayer, isOwnLayer: sourceLayer === view.layer, capture: view.snapshotBitmap(in: rect)?.cgImage) else { return }
        flight.launch(source, mediaId: mediaId)
    })
    hooks.appendPackEmojiWithContext = { interaction, text, analyticsContext in
        if let interaction = interaction as? ChatInteraction {
            interaction.appendTextObserved(text, analyticsContext: analyticsContext)
        } else {
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            _ = interaction.appendText(text.excludingAnalytics, selectedRange: nil)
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
    EntertainmentUIHooks.install(hooks)
    AppActions.register(.forumMakeTopicEmojiPicker) { context, input in
        let (peerId, onPick) = input
        let panel = EmojiesPanel()
        guard let emojis = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": "forumTopic"], native: ["panel": panel]) as? LoomScreenController else { return nil }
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
        guard let created = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": "channelReactions"], native: ["panel": panel]) as? LoomScreenController else { return nil }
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
}
