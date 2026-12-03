import Cocoa
import TGUIKit
import GalleryUI
import LocalAnimations
import AudioPlayerUI

func installGalleryUIHooks() {
    GalleryHooks.install(GalleryHooks(executeLink: { link, afterComplete in
        if let link = link as? inAppLink {
            execute(inapp: link, afterComplete: afterComplete)
        }
    }, pauseGlobalAudio: { context in
        guard let context = context as? AccountContext else {
            return false
        }
        if let pauseMusic = context.sharedContext.getAudioPlayer()?.pause() {
            return pauseMusic
        }
        return false
    }, resumeGlobalAudio: { context in
        guard let context = context as? AccountContext else {
            return
        }
        _ = context.sharedContext.getAudioPlayer()?.play()
    }, makeRateMenuItem: { volume, minValue, maxValue, midValue, didUpdateValue in
        return SliderContextMenuItem(volume: volume, minValue: minValue, maxValue: maxValue, midValue: midValue, drawable: MenuAnimation.menu_speed, drawable_muted: MenuAnimation.menu_speed, didUpdateValue)
    }))
}
