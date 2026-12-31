import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import ImageDecodeXPC
import InputDataUI
import LottiePlayer
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import UniqueGiftBackground

public final class RenderingVisibility {
    private var observation: PlatformObservation?
    private let isVisible: () -> Bool
    private let apply: (Bool) -> Void

    public init(center: NotificationCenter = .default, names: [Notification.Name]? = nil,
                isRunning: Bool? = nil,
                isVisible: @escaping () -> Bool = {
                    let app = Platform.current.application
                    return !app.isHidden && app.isVisible
                },
                apply: @escaping (Bool) -> Void = { visible in
                    LoomScreenFrames.shared.isForeground = visible
                    setLottieRenderingSuspended(!visible)
                }) {
        (self.isVisible, self.apply) = (isVisible, apply)
        let app = Platform.current.application
        let observed = names ?? [PlatformApplicationEvent.didHide, .didUnhide, .didChangeOcclusionState, .windowDidMiniaturize, .windowDidDeminiaturize].map(app.notification)
        observation = center.observe(observed) { [weak self] in
            Queue.mainQueue().async { self?.refresh() }
        }
        if isRunning ?? app.isRunning { refresh() }
    }

    public func refresh() { apply(isVisible()) }

    deinit { observation?.cancel() }
}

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
