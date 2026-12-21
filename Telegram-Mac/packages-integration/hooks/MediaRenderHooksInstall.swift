import InputDataUI
import Cocoa
import FeatureNavigation
import TelegramMedia
import LockdownDialogs
import TelegramHelpers
import LoomAppKit
import ChatListUI
import FeatureScreensUI
import SwiftSignalKit
import TelegramCore
import DocumentXPC
import EntertainmentUI

extension DownloadedMediaStoreManagerImpl: @retroactive DownloadedMediaStoreManager {}

private func fetchManagerCategory(_ category: MediaFetchCategory) -> FetchManagerCategory {
    switch category {
    case .image: return .image
    case .file: return .file
    case .voice: return .voice
    case .animation: return .animation
    }
}

func installMediaRenderHooks() {
    MediaRenderHooks.install(MediaRenderHooks(themePreview: { palette, wallpaper, backgroundMode in
        return generateThemePreview(for: palette, wallpaper: wallpaper, backgroundMode: backgroundMode)
    }, drawBackground: { backgroundMode, palette, bubbled, rect, ctx in
        drawBg(backgroundMode, isDark: palette.isDark, bubbled: bubbled, rect: rect, in: ctx)
    }, topicIcon: { size, backgroundColors, strokeColors, title in
        return generateTopicIcon(size: size, backgroundColors: backgroundColors, strokeColors: strokeColors, title: title)
    }, interactiveSymbolData: { baseSymbol, synchronous in
        appDelegate?.currentApplicationContext?.context.diceCache.interactiveSymbolData(baseSymbol: baseSymbol, synchronous: synchronous) ?? .complete()
    }, savePanel: { path, ext, window, defaultName in
        savePanel(file: path, ext: ext, for: window, defaultName: defaultName)
    }, showSavedPathSuccess: { path in
        FeatureFilePanelsHooks.showSavedPathSuccess(path)
    }, confirmLockdownCategory: { window, category, scope, title, information, action, blockedInformation, useLoomCaption, completion in
        confirmLockdownCategory(for: window, category: category, scope: scope, title: title, information: information, action: action, blockedInformation: blockedInformation, useLoomCaption: useLoomCaption, completion: completion)
    }, alert: { window, info in
        LoomAppUI.info(info, for: window)
    }, toast: { window, text, button, callback in
        LoomAppUI.toast(text, button: button, for: window, callback: callback.map { action in { _ in action() } })
    }, fetchArchiveMediaResource: { resource in
        return Signal { subscriber in
            subscriber.putNext(.reset)
            let source: ArchiveSource = .resource(resource)
            let disposable = archiver.archive(source, startIfNeeded: true).start(next: { status in
                switch status {
                case let .done(url):
                    if resource.path.contains("tg_temp_archive_") {
                        try? FileManager.default.removeItem(atPath: resource.path)
                    }
                    subscriber.putNext(.moveLocalFile(path: url.path))
                    subscriber.putCompletion()
                    archiver.remove(source)
                case .fail:
                    subscriber.putError(.generic)
                    subscriber.putCompletion()
                default:
                    break
                }
            }, completed: {
                subscriber.putCompletion()
            })
            return ActionDisposable {
                disposable.dispose()
            }
        }
    }, interactivelyFetched: { context, category, messageId, mediaReference, resourceReference, ranges, statsCategory, userInitiated in
        guard let fetchManager = accountFetchManager(for: context) else { return .complete() }
        return fetchManager.interactivelyFetched(category: fetchManagerCategory(category), location: .chat(messageId.peerId), locationKey: .messageId(messageId), mediaReference: mediaReference, resourceReference: resourceReference, ranges: ranges, statsCategory: statsCategory, elevatedPriority: false, userInitiated: userInitiated, priority: .userInitiated)
    }, cancelInteractiveFetches: { context, category, messageId, resource in
        accountFetchManager(for: context)?.cancelInteractiveFetches(category: fetchManagerCategory(category), location: .chat(messageId.peerId), locationKey: .messageId(messageId), resource: resource)
    }, toggleInteractiveFetchPaused: { context, resourceId, isPaused in
        accountFetchManager(for: context)?.toggleInteractiveFetchPaused(resourceId: resourceId, isPaused: isPaused)
    }, fetchStatus: { context, category, messageId, resource in
        guard let fetchManager = accountFetchManager(for: context) else { return .single(.Local) }
        return fetchManager.fetchStatus(category: fetchManagerCategory(category), location: .chat(messageId.peerId), locationKey: .messageId(messageId), resource: resource)
    }, presentStickerPreview: { source, window, context, initial, tracksPress in
        QuickPreviewPlayback.present(source, window: window, context: context, initial: initial, tracksPress: tracksPress)
    }, wallpaperSVGImage: { data, size, pattern, scale, completion in
        let preview = pattern.flatMap { DocumentImagePreview(image: $0.0, size: $0.1) }
        let request = DocumentClient.fast.wallpaperSVG(data: data, size: size, pattern: preview, scale: scale) { value in
            completion(value?.image?.makeImage())
        }
        return ActionDisposable { request.cancel() }
    }, requiresPDFService: { data, isLocal in
        return DocumentReceivedMedia.requiresPDFService(data, isLocal: isLocal)
    }, renderReceivedPDFPreview: { data, completion in
        let request = DocumentClient.shared.renderReceivedPDFPreview(data: data) { page in
            completion(page.map { NSImage(cgImage: $0.image, size: $0.imageSize) })
        }
        return ActionDisposable { request.cancel() }
    }, makeLottieRendererFromData: { data, fitz, maxSize in
        LottieRenderHooks.shared.makeRendererFromData(data, fitz, maxSize).map { r in
            MediaLottieRenderer(endFrame: { r.endFrame() }, renderFrameIfPossible: { r.renderFrameIfPossible(with: $0, pixels: &$1, width: $2, height: $3, bytesPerRow: $4) })
        }
    }))
    QRCodeHooks.install(QRCodeHooks(addCorners: { context, arguments, scale in
        addCorners(context, arguments: arguments, scale: scale)
    }))
}
