import Foundation
import FeatureNavigation
import ImageDecodeXPC
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils
import ThemeSettings

let customWallpaperMaxPixelSide: CGFloat = 4096

private func customWallpaperData(_ path: String) -> Data? {
    let limit = 10 * 1024 * 1024
    guard let data = isolatedImageData(contentsOf: URL(fileURLWithPath: path)),
          let size = isolatedImportPixelSize(data: data) else { return nil }
    if data.count < limit, max(size.width, size.height) <= customWallpaperMaxPixelSide { return data }
    let side = Int(customWallpaperMaxPixelSide)
    guard let image = isolatedImportCGImage(data: data, maxPixelSize: side, preservingSourceColorSpace: true),
          max(image.width, image.height) <= side, let jpeg = compressImageToJPEG(image, quality: 0.9),
          jpeg.count < limit else { return nil }
    return jpeg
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
            let load = deferred { [account = context.account] in
                customWallpaperData(path).map { importWallpaperImage(account: account, data: $0) } ?? .single(nil)
            } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue
            self.work.set(load.start(next: { [weak self] images in
                guard self?.revision == current else { return }
                completion(images.map { .image($0, settings: WallpaperSettings()) })
            }))
        }
    }
}
