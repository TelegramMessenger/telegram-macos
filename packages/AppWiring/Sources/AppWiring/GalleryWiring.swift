import CaptureExclusion
import DocumentXPC
import GalleryUI
import InstantPageRendering
import TelegramMedia

extension MediaPlaybackControlCenter: @retroactive GalleryMediaPlaybackControl {}

public func galleryHooks() -> GalleryHooks {
    var hooks = GalleryHooks(executeLink: { link, afterComplete in
        if let link = link as? inAppLink { execute(inapp: link, afterComplete: afterComplete) }
    }, pauseGlobalAudio: { APController.current($0)?.pause() ?? false }, resumeGlobalAudio: { _ = APController.current($0)?.play() })
    hooks.makeMediaPlaybackControl = { MediaPlaybackControlCenter() }
    hooks.documentPreviewFormat = DocumentFilePreview.format
    hooks.prepareDocumentPreview = { url, format, completion in
        let cancellation = DocumentFilePreview.prepareDocument(at: url, formatHint: format, pdf: DocumentPreviewRenderer.pdf, completion: completion)
        return { cancellation.cancel() }
    }
    hooks.instantPageMedias = { webpage in instantPageMedias(for: webpage).map { .init(index: $0.index, media: $0.media, webpage: $0.webpage) } }
    hooks.addCaptureExclusion = { context, window, view in
        guard let manager = accountCaptureExclusionManager(for: context) else { return nil }
        let token = manager.addExclusion(for: window, view: view)
        return { [weak window] in
            if let window { manager.removeExclusion(token, for: window) }
        }
    }
    hooks.reapplyCaptureExclusion = { context, window in accountCaptureExclusionManager(for: context)?.forceReapply(for: window) }
    return hooks
}
