import ChatCore
import GalleryUI

func connectGallery() {
    GalleryHooks.executeLink = { link, afterComplete in
        if let link = link as? inAppLink { execute(inapp: link, afterComplete: afterComplete) }
    }
}
