import TelegramMedia
import ChatHeaderPanels
import DocumentXPC
import InstantPageRendering
import SwiftSignalKit
import GalleryUI

extension MediaPlaybackControlCenter: @retroactive GalleryMediaPlaybackControl {}

func galleryInstantMedia(_ media: InstantPageMedia) -> GalleryInstantMedia {
    return GalleryInstantMedia(index: media.index, media: media.media, webpage: media.webpage, url: media.url.map(AnyHashable.init), caption: media.caption, credit: media.credit)
}

func installGalleryUIHooks() {
    var hooks = GalleryHooks(executeLink: { link, afterComplete in
        if let link = link as? inAppLink {
            execute(inapp: link, afterComplete: afterComplete)
        }
    }, pauseGlobalAudio: { context in
        APController.current(context)?.pause() ?? false
    }, resumeGlobalAudio: { context in
        _ = APController.current(context)?.play()
    })
    hooks.makeMediaPlaybackControl = {
        MediaPlaybackControlCenter()
    }
    hooks.documentPreviewFormat = DocumentFilePreview.format
    hooks.prepareDocumentPreview = { url, format, completion in
        let cancellation = DocumentFilePreview.prepareDocument(at: url, formatHint: format, pdf: DocumentPreviewRenderer.pdf, completion: completion)
        return { cancellation.cancel() }
    }
    hooks.instantPageMedias = { webpage in
        instantPageMedias(for: webpage).map(galleryInstantMedia)
    }
    hooks.addCaptureExclusion = { context, window, view in
        guard let manager = accountCaptureExclusionManager(for: context) else {
            return nil
        }
        let token = manager.addExclusion(for: window, view: view)
        return { [weak window] in
            guard let window else {
                return
            }
            manager.removeExclusion(token, for: window)
        }
    }
    hooks.reapplyCaptureExclusion = { context, window in
        accountCaptureExclusionManager(for: context)?.forceReapply(for: window)
    }
    GalleryHooks.install(hooks)
}
