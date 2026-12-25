import Foundation
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore

public final class MemoryPressureMonitor {
    public typealias Schedule = (Double, @escaping () -> Void) -> Disposable
    private enum Unused { case no, waiting, released }

    private let accounts: () -> SharedAccountCore?
    private let isActive: () -> Bool, isOnScreen: () -> Bool
    private let schedule: Schedule
    private let purge: () -> Void, releaseUnused: () -> Void, restore: () -> Void, trim: () -> Int
    private let trimTimer = MetaDisposable(), unusedTimer = MetaDisposable(), reliefTimer = MetaDisposable(), secondaryTimer = MetaDisposable()
    private var unused = Unused.no
    private var pressure: PlatformObservation?
    private var observers: [NSObjectProtocol] = []

    public static func onMainQueue(after delay: Double, _ action: @escaping () -> Void) -> Disposable {
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: action, queue: .mainQueue())
        timer.start()
        return ActionDisposable { timer.invalidate() }
    }

    public init(accounts: @escaping () -> SharedAccountCore?, pressure: PlatformMemoryPressure = Platform.current.memoryPressure, isActive: @escaping () -> Bool = { Platform.current.application.isActive },
                isOnScreen: @escaping () -> Bool = { Platform.current.application.isVisible }, schedule: @escaping Schedule = MemoryPressureMonitor.onMainQueue,
                trim: @escaping () -> Int = PlatformAllocator.releaseFreeMemory, purge: @escaping () -> Void, releaseUnused: @escaping () -> Void, restore: @escaping () -> Void) {
        (self.accounts, self.isActive, self.isOnScreen, self.schedule) = (accounts, isActive, isOnScreen, schedule)
        (self.purge, self.releaseUnused, self.restore, self.trim) = (purge, releaseUnused, restore, trim)
        self.pressure = pressure.observe(on: .main) { [weak self] in self?.handle($0) }
        observe(.didResignActive) { $0.becameInactive() }
        observe(.didBecomeActive) { $0.becameActive() }
        for event: PlatformApplicationEvent in [.didHide, .didUnhide, .didChangeOcclusionState, .windowDidChangeOcclusion, .windowDidMiniaturize, .windowDidDeminiaturize, .windowWillClose] {
            observe(event) { monitor in DispatchQueue.main.async { [weak monitor] in monitor?.updateUnused() } }
        }
        updateUnused()
        releaseSecondary(after: 30)
    }

    deinit {
        pressure?.cancel()
        [trimTimer, unusedTimer, reliefTimer, secondaryTimer].forEach { $0.dispose() }
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    private func observe(_ event: PlatformApplicationEvent, _ action: @escaping (MemoryPressureMonitor) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: Platform.current.application.notification(event), object: nil, queue: .main) { [weak self] _ in self.map(action) })
    }

    private func handle(_ level: PlatformMemoryPressureLevel) {
        purge()
        accounts()?.clearDatabaseMemoryCaches()
        trimAllocator("pressure \(level): caches purged, allocator released")
    }

    private func becameActive() {
        trimTimer.set(nil)
        updateUnused()
        restore()
    }

    private func becameInactive() {
        trimTimer.set(schedule(20) { [weak self] in
            guard let self, !self.isActive() else { return }
            accounts()?.releaseDatabaseMemory()
            trimTimer.set(schedule(1) { [weak self] in
                if let self, !self.isActive() { trimAllocator("inactive trim released") }
            })
        })
        updateUnused()
    }

    private func updateUnused() {
        guard !isActive(), !isOnScreen() else {
            unusedTimer.set(nil)
            unused = .no
            return
        }
        guard unused == .no else { return }
        unused = .waiting
        unusedTimer.set(schedule(3 * 60) { [weak self] in
            guard let self else { return }
            unused = isActive() || isOnScreen() ? .no : .released
            if unused == .released { release() }
        })
    }

    private func release() {
        let images = LoomScopedImageCache.removeUnusedFromAll()
        releaseUnused()
        accounts()?.clearDatabaseMemoryCaches()
        reliefTimer.set(schedule(1) { [weak self] in self?.trimAllocator("unused release: \(images / 1024) KB of cached images, allocator released") })
    }

    private func releaseSecondary(after delay: Double) {
        secondaryTimer.set(schedule(delay) { [weak self] in
            self?.accounts()?.releaseDatabaseMemory(keepingPrimary: true)
            self?.releaseSecondary(after: 2 * 60)
        })
    }

    private func trimAllocator(_ event: String) {
        let released = trim() / 1024
        Logger.shared.log("Memory", "\(event) \(released) KB")
    }
}
