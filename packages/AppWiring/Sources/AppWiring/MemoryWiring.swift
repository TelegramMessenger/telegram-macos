import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import ImageDecodeXPC
import PlatformServices
import TelegramContext
import TelegramTheme
import UniqueGiftBackground

public extension MemoryPressureMonitor {
    convenience init(accounts: @escaping () -> SharedAccountCore?, isOnScreen: @escaping () -> Bool = { Platform.current.application.isVisible }, purge: @escaping () -> Void = {}, releaseUnused: @escaping () -> Void = {}) {
        self.init(accounts: accounts, isOnScreen: isOnScreen, purge: {
            purgeImageCachesForMemoryPressure()
            ImageDecodeClient.shared.purgeCache()
            UniqueGiftBackgroundCache.shared.removeAll()
            UniqueGiftPatternGlyphs.shared.removeAll()
            URLCache.shared.removeAllCachedResponses()
            purge()
        }, releaseUnused: {
            releaseUnusedBuiltinBackground()
            UniqueGiftPatternGlyphs.shared.removeAll()
            releaseUnused()
        }, restore: restoreReleasedBuiltinBackground)
    }
}
