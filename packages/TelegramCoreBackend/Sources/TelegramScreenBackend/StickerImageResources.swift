import SwiftSignalKit
import TelegramCore
import TelegramUtils

public extension TelegramEngine.Resources {
    var stickerImages: StickerImageResources {
        StickerImageResources(cached: { [self] resource, representation, complete, fetch, synchronous in
            cachedRepresentation(resource: EngineMediaResource(resource), representation: representation, complete: complete, fetch: fetch, attemptSynchronously: synchronous)
            |> map { $0.mediaResourceData }
        }, fetch: { [self] file, resource in
            fetch(reference: file.stickerResourceReference(resource), userLocation: file.userLocation, userContentType: file.userContentType).start()
        })
    }
}
