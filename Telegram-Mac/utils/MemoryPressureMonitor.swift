import AppWiring
import PlatformServices
import TelegramContext
import ModelPreviewUI
import StoriesUI
import GalleryUI
import AIAssistantUI

extension MemoryPressureMonitor {
    convenience init() {
        self.init(accounts: { appDelegate?.sharedApplicationContextValue?.sharedContext }, isOnScreen: {
            let application = Platform.current.application
            return !application.isHidden && (hasPictureInPicture || application.openWindows.contains {
                let state = application.windowState($0)
                return state.isOrderedIn && state.canBecomeMain && state.isVisible
            })
        }, purge: {
            purgeStoryImageCache()
            AIAssistantChats.releaseUnused()
            ModelPreviewStore.shared.purge()
        }, releaseUnused: {
            ModelPreviewStore.shared.purge()
            AIAssistantChats.releaseUnused()
        })
    }
}
