import AppWiring
import GalleryUI

func installGalleryUIHooks() {
    #if DEBUG
    var hooks = galleryHooks()
    hooks.previewLoomFile = LoomDebugPreview.open
    GalleryHooks.install(hooks)
    #endif
}
