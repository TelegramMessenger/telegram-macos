import Cocoa
import AlertsUI
import AudioPlayerCore
import LockdownDialogs
import ArchiveUtils
import TGUIKit
import ChatListUI
import FetchManager
import FilePanels
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import DiceCache
import DocumentXPC
import EntertainmentUI
import QRCodeUtils

extension DownloadedMediaStoreManagerImpl: @retroactive DownloadedMediaStoreManager {}

private var soundEffectPlayers: [String: MediaPlayer] = [:]

private func fetchManagerCategory(_ category: MediaFetchCategory) -> FetchManagerCategory {
    switch category {
    case .image:
        return .image
    case .file:
        return .file
    case .voice:
        return .voice
    case .animation:
        return .animation
    }
}

func installMediaRenderHooks() {
    MediaRenderHooks.install(MediaRenderHooks(themePreview: { palette, wallpaper, backgroundMode in
        return generateThemePreview(for: palette, wallpaper: wallpaper, backgroundMode: backgroundMode)
    }, drawBackground: { backgroundMode, palette, bubbled, rect, ctx in
        drawBg(backgroundMode, palette: palette, bubbled: bubbled, rect: rect, in: ctx)
    }, topicIcon: { size, backgroundColors, strokeColors, title in
        return generateTopicIcon(size: size, backgroundColors: backgroundColors, strokeColors: strokeColors, title: title)
    }, interactiveSymbolData: { baseSymbol, synchronous in
        guard let diceCache = currentDiceCache else {
            return .complete()
        }
        return diceCache.interactiveSymbolData(baseSymbol: baseSymbol, synchronous: synchronous)
    }, savePanel: { path, ext, window, defaultName in
        savePanel(file: path, ext: ext, for: window, defaultName: defaultName)
    }, showSavedPathSuccess: { path in
        FilePanelsHooks.shared?.showSavedPathSuccess(path)
    }, confirmLockdownCategory: { window, category, scope, title, information, action, blockedInformation, useLoomCaption, completion in
        confirmLockdownCategory(for: window, category: category, scope: scope, title: title, information: information, action: action, blockedInformation: blockedInformation, useLoomCaption: useLoomCaption, completion: completion)
    }, alert: { window, info in
        alert(for: window, info: info)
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
        StickerPreviewLoomLibrary.present(source, window: window, context: context, initial: initial, tracksPress: tracksPress)
    }, wallpaperSVGImage: { data, size, pattern, scale, completion in
        let preview = pattern.flatMap { DocumentImagePreview(image: $0.0, size: $0.1) }
        let request = DocumentClient.fast.wallpaperSVG(data: data, size: size, pattern: preview, scale: scale) { value in
            completion(value?.image?.makeImage())
        }
        return ActionDisposable { request.cancel() }
    }, wallpaperSVGMetadata: { data, size, completion in
        let request = DocumentClient.fast.wallpaperSVG(data: data, size: size, render: false) { value in
            completion(value?.metadata?.jsonData())
        }
        return ActionDisposable { request.cancel() }
    }, requiresPDFService: { data, isLocal in
        return DocumentReceivedMedia.requiresPDFService(data, isLocal: isLocal)
    }, renderReceivedPDFPreview: { data, completion in
        let request = DocumentClient.shared.renderReceivedPDFPreview(data: data) { page in
            completion(page.map { NSImage(cgImage: $0.image, size: $0.imageSize) })
        }
        return ActionDisposable { request.cancel() }
    }))
    SoundEffectPlay.installPlayer { postbox, resource, volume in
        let player = MediaPlayer(postbox: postbox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: resource), streamable: false, video: false, preferSoftwareDecoding: false, enableSound: true, volume: volume, fetchAutomatically: true)
        soundEffectPlayers[resource.id.stringRepresentation] = player
        player.play()
        player.actionAtEnd = .action({
            DispatchQueue.main.async {
                soundEffectPlayers.removeValue(forKey: resource.id.stringRepresentation)
            }
        })
    }
    QRCodeHooks.install(QRCodeHooks(addCorners: { context, arguments, scale in
        addCorners(context, arguments: arguments, scale: scale)
    }))
    makeLottieSoundPlayer = { file, postbox in
        let player = MediaPlayer(postbox: postbox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: file.resource), streamable: false, video: false, preferSoftwareDecoding: false, enableSound: true, baseRate: 1.0, fetchAutomatically: true)
        return {
            player.play()
        }
    }
}
