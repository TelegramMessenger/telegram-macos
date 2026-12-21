import TelegramMediaImages
import Foundation
import TelegramCore

import LoomAppKit; import FoundationUtils
import TelegramContext
import TelegramTheme
import SwiftSignalKit



public final class GIFContainer {
    public let player = GifPlayerBuffer()
    private let fetchDisposable = MetaDisposable()
    private let playerDisposable = MetaDisposable()

    public init() {}

    deinit {
        fetchDisposable.dispose()
        playerDisposable.dispose()
    }

    public func setPlayable(_ playable: Bool) {
        playerDisposable.set(nil)
        if !playable {
            player.ticking = false
        } else if !player.ticking {
            let delayed = Signal<Void, NoError>.single(()) |> delay(0.05, queue: Queue.mainQueue())
            playerDisposable.set(delayed.start(next: { [weak self] _ in self?.player.ticking = true }))
        }
    }

    public func update(with fileReference: FileMediaReference, size imageSize: NSSize, context: any AccountContextProtocol) {
        let backingScaleFactor = player.slot.view.backingScaleFactor
        let size = (fileReference.media.dimensions?.size ?? imageSize).aspectFilled(imageSize)
        let arguments = TransformImageArguments(corners: LoomImageOptions(radius:0), imageSize: size, boundingSize: imageSize)

        let signal = chatMessageVideo(account: context.account, fileReference: fileReference, scale: backingScaleFactor, autoFetchFullSize: true)
        player.thumbnailLayer.display(signal, arguments: arguments, cached: cachedMedia(media: fileReference.media, arguments: arguments, scale: backingScaleFactor), clear: false, cacheImage: { result in
            cacheMedia(result, media: fileReference.media, arguments: arguments, scale: backingScaleFactor)
        })

        player.update(fileReference, context: context)

        fetchDisposable.set(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(fileReference.media.resource), statsCategory: .file).start())
    }
}
