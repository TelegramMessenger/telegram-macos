import Cocoa
import SwiftSignalKit
import TelegramCore
import Postbox
#if SHARE
import TelegramThemeShare
#else
import TGUIKit
import TelegramTheme
import UniqueGiftBackground
import AvatarUI
import ModelPreviewUI
import ImageDecodeXPC
import StoriesUI
import GalleryUI
import AIAssistantUI
#endif

public final class MemoryPressureMonitor {
    private let source: DispatchSourceMemoryPressure
    private let isActive: () -> Bool
    private let isOnScreen: () -> Bool
    private let inactiveTrimDelay: Double
    private let unusedReleaseDelay: Double
    private var trimTimer: SwiftSignalKit.Timer?
    private var secondaryReleaseTimer: SwiftSignalKit.Timer?
    private var unusedReleaseTimer: SwiftSignalKit.Timer?
    private var releasedWhileUnused = false
    private var observers: [NSObjectProtocol] = []

    public static func anyContentOnScreen() -> Bool {
        if NSApp.isHidden {
            return false
        }
        #if !SHARE
        if hasPictureInPicture {
            return true
        }
        #endif
        return NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain && $0.occlusionState.contains(.visible) })
    }

    public init(isActive: @escaping () -> Bool = { NSApp.isActive }, isOnScreen: @escaping () -> Bool = MemoryPressureMonitor.anyContentOnScreen, inactiveTrimDelay: Double = 20, unusedReleaseDelay: Double = 3 * 60, secondaryReleaseDelay: Double = 30, secondaryReleaseInterval: Double = 2 * 60) {
        self.isActive = isActive
        self.isOnScreen = isOnScreen
        self.inactiveTrimDelay = inactiveTrimDelay
        self.unusedReleaseDelay = unusedReleaseDelay
        self.source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        self.source.setEventHandler { [weak self] in
            self?.handlePressure()
        }
        self.source.resume()

        let center = NotificationCenter.default
        self.observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.becameInactive()
        })
        self.observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.becameActive()
        })
        for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification, NSApplication.didChangeOcclusionStateNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
            self.observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateUnusedRelease()
                }
            })
        }
        self.updateUnusedRelease()
        #if !SHARE
        self.scheduleSecondaryRelease(after: secondaryReleaseDelay, interval: secondaryReleaseInterval)
        #endif
    }

    private var isUnused: Bool {
        return !self.isActive() && !self.isOnScreen()
    }

    deinit {
        self.source.cancel()
        self.trimTimer?.invalidate()
        self.unusedReleaseTimer?.invalidate()
        self.secondaryReleaseTimer?.invalidate()
        for observer in self.observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func handlePressure() {
        let event = self.source.data
        purgeImageCachesForMemoryPressure()
        #if !SHARE
        purgeAvatarClipImageCache()
        ImageDecodeClient.shared.purgeCache()
        purgeStoryImageCache()
        AIAssistantChats.releaseUnused()
        UniqueGiftBackgroundCache.shared.removeAll()
        UniqueGiftPatternGlyphs.shared.removeAll()
        ModelPreviewStore.shared.purge()
        MemoryPressureMonitor.clearDatabaseCaches()
        #endif
        URLCache.shared.removeAllCachedResponses()
        let released = self.trimAllocator()
        Logger.shared.log("Memory", "pressure \(event.contains(.critical) ? "critical" : "warning"): caches purged, allocator released \(released / 1024) KB")
    }

    private func becameActive() {
        self.trimTimer?.invalidate()
        self.trimTimer = nil
        self.updateUnusedRelease()
        #if !SHARE
        restoreReleasedBuiltinBackground()
        #endif
    }

    private func becameInactive() {
        self.trimTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: self.inactiveTrimDelay, repeat: false, completion: { [weak self] in
            guard let self, !self.isActive() else {
                return
            }
            #if !SHARE
            MemoryPressureMonitor.releaseDatabasePages()
            #endif
            Queue.mainQueue().after(1.0, { [weak self] in
                guard let self, !self.isActive() else {
                    return
                }
                let released = self.trimAllocator()
                Logger.shared.log("Memory", "inactive trim released \(released / 1024) KB")
            })
        }, queue: .mainQueue())
        self.trimTimer = timer
        timer.start()
        self.updateUnusedRelease()
    }

    private func updateUnusedRelease() {
        guard self.isUnused else {
            self.unusedReleaseTimer?.invalidate()
            self.unusedReleaseTimer = nil
            self.releasedWhileUnused = false
            return
        }
        guard !self.releasedWhileUnused, self.unusedReleaseTimer == nil else {
            return
        }
        let releaseTimer = SwiftSignalKit.Timer(timeout: self.unusedReleaseDelay, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.unusedReleaseTimer = nil
            guard self.isUnused else {
                return
            }
            self.releasedWhileUnused = true
            self.releaseUnused()
        }, queue: .mainQueue())
        self.unusedReleaseTimer = releaseTimer
        releaseTimer.start()
    }

    private func releaseUnused() {
        #if !SHARE
        let images = ScopedImageCache.removeUnusedFromAll()
        releaseUnusedBuiltinBackground()
        UniqueGiftPatternGlyphs.shared.removeAll()
        ModelPreviewStore.shared.purge()
        AIAssistantChats.releaseUnused()
        MemoryPressureMonitor.clearDatabaseCaches()
        Queue.mainQueue().after(1.0, { [weak self] in
            guard let self else {
                return
            }
            let released = self.trimAllocator()
            Logger.shared.log("Memory", "unused release: \(images / 1024) KB of cached images, allocator released \(released / 1024) KB")
        })
        #endif
    }

    #if !SHARE
    private func scheduleSecondaryRelease(after delay: Double, interval: Double) {
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            MemoryPressureMonitor.releaseSecondaryDatabasePages()
            guard let self else {
                return
            }
            let repeating = SwiftSignalKit.Timer(timeout: interval, repeat: true, completion: {
                MemoryPressureMonitor.releaseSecondaryDatabasePages()
            }, queue: .mainQueue())
            self.secondaryReleaseTimer = repeating
            repeating.start()
        }, queue: .mainQueue())
        self.secondaryReleaseTimer = timer
        timer.start()
    }

    private static func releaseSecondaryDatabasePages() {
        appDelegate?.sharedApplicationContextValue?.sharedContext.releaseSecondaryDatabaseMemory()
    }

    private static func clearDatabaseCaches() {
        appDelegate?.sharedApplicationContextValue?.sharedContext.clearDatabaseMemoryCaches()
    }

    private static func releaseDatabasePages() {
        appDelegate?.sharedApplicationContextValue?.sharedContext.releaseDatabaseMemory()
    }
    #endif

    @discardableResult
    private func trimAllocator() -> Int {
        return malloc_zone_pressure_relief(nil, 0)
    }
}
