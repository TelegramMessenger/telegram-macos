import TelegramMedia
import FeatureNavigation
import TelegramContext
import ThemeSettings
import Foundation
import ImageDecodeXPC
import TelegramCore
import SwiftSignalKit
import TelegramUtils

private let customWallpaperMaxFileSize = 10 * 1024 * 1024
let customWallpaperMaxPixelSide: CGFloat = 4096
private let customWallpaperDownscaledQuality: Float = 0.9

func importCustomWallpaperImage(account: Account, path: String) -> Signal<[TelegramMediaImageRepresentation]?, NoError> {
    let read = Signal<Data?, NoError> { subscriber in
        subscriber.putNext(customWallpaperData(path: path))
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
    return read |> mapToSignal { data -> Signal<[TelegramMediaImageRepresentation]?, NoError> in
        return data.map { importWallpaperImage(account: account, data: $0) } ?? .single(nil)
    } |> deliverOnMainQueue
}

private func customWallpaperData(path: String) -> Data? {
    guard let data = isolatedImageData(contentsOf: URL(fileURLWithPath: path)), let pixelSize = isolatedImportPixelSize(data: data) else { return nil }
    if data.count < customWallpaperMaxFileSize, max(pixelSize.width, pixelSize.height) <= customWallpaperMaxPixelSide { return data }
    guard let downscaled = isolatedImportCGImage(data: data, maxPixelSize: Int(customWallpaperMaxPixelSide), preservingSourceColorSpace: true), max(downscaled.width, downscaled.height) <= Int(customWallpaperMaxPixelSide), let downscaledData = compressImageToJPEG(downscaled, quality: customWallpaperDownscaledQuality), downscaledData.count < customWallpaperMaxFileSize else {
        return nil
    }
    return downscaledData
}

final class WallpaperImport {
    private let work = MetaDisposable()
    private var panelOpen = false
    private(set) var revision = 0
    deinit { work.dispose() }
    func cancel() {
        revision += 1
        work.set(nil)
    }
    func choose(_ context: any AccountContextProtocol, completion: @escaping (Wallpaper?) -> Void) {
        guard !panelOpen else { return }
        cancel()
        panelOpen = true
        let current = revision
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, for: context.window) { [weak self] paths in
            guard let self else { return }
            self.panelOpen = false
            guard self.revision == current, let path = paths?.first else { return }
            let load = importCustomWallpaperImage(account: context.account, path: path)
            self.work.set(load.start(next: { [weak self] images in
                guard self?.revision == current else { return }
                completion(images.map { .image($0, settings: WallpaperSettings()) })
            }))
        }
    }
    func cache(_ wallpaper: TelegramWallpaper?, account: Account, completion: @escaping () -> Void) {
        guard let wallpaper else { return completion() }
        let current = revision, cached = moveWallpaperToCache(engine: TelegramEngine(account: account), wallpaper: .init(wallpaper))
        work.set((cached |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in if self?.revision == current { completion() } }))
    }
}
