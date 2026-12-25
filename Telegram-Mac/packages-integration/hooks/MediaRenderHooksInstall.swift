import LoomUI
import InputDataUI
import FeatureNavigation
import TelegramMedia
import LockdownDialogs
import TelegramHelpers
import ChatListUI
import FeatureScreensUI
import SwiftSignalKit
import TelegramCore
import DocumentXPC
import PlatformMac
import PlatformServices
import EntertainmentUI

func installMediaRenderHooks() {
    MediaRenderHooks.install(MediaRenderHooks(themePreview: { palette, wallpaper, backgroundMode in
        return generateThemePreview(for: palette, wallpaper: wallpaper, backgroundMode: backgroundMode)
    }, interactiveSymbolData: { baseSymbol, synchronous in
        appDelegate?.currentApplicationContext?.context.diceCache.interactiveSymbolData(baseSymbol: baseSymbol, synchronous: synchronous) ?? .complete()
    }, savePanel: { path, ext, window, defaultName in
        FeatureFilePanelsHooks.savePanel(file: path, ext: ext, for: window, defaultName: defaultName)
    }, showSavedPathSuccess: { FeatureFilePanelsHooks.showSavedPathSuccess($0) }, activeWindow: { mainWindow }, confirmLockdownCategory: { window, category, scope, title, information, action, blockedInformation, useLoomCaption, completion in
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
    }, presentStickerPreview: { source, window, context, initial, tracksPress in
        QuickPreviewPlayback.present(source, window: window, context: context, initial: initial, tracksPress: tracksPress)
    }, wallpaperSVGImage: { data, size, pattern, scale, completion in
        let preview = pattern.flatMap { DocumentImagePreview(image: PlatformImage($0.0), size: $0.1) }
        let request = DocumentClient.fast.wallpaperSVG(data: data, size: size, pattern: preview, scale: scale) { value in
            completion(value?.image?.makeImage()?.cgImage)
        }
        return ActionDisposable { request.cancel() }
    }, requiresPDFService: { data, isLocal in
        return DocumentReceivedMedia.requiresPDFService(data, isLocal: isLocal)
    }, renderReceivedPDFPreview: { data, completion in
        let request = DocumentClient.shared.renderReceivedPDFPreview(data: data) { page in
            completion(page.flatMap { page in page.raster.cgImage.map { LoomImage($0, size: page.imageSize) } })
        }
        return ActionDisposable { request.cancel() }
    }, makeLottieRendererFromData: { data, fitz, maxSize in
        LottieRenderHooks.shared.makeRendererFromData(data, fitz, maxSize).map { r in
            MediaLottieRenderer(endFrame: { r.endFrame() }, renderFrameIfPossible: { r.renderFrameIfPossible(with: $0, pixels: &$1, width: $2, height: $3, bytesPerRow: $4) })
        }
    }))
}
