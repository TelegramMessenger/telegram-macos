import AppWiring
import CodeHighlightXPC
import DocumentXPC
import FeatureNavigation
import Foundation
import ImageDecodeXPC
import LockdownDialogs
import LoomUI
import LottiePlayer
import LottieRenderXPC
import MediaDecodeXPC
import SceneEffects
import TelegramCore

extension LottieRemoteRenderer: @retroactive LottieFrameRenderer {}

private final class IsolatedServiceEarlyLog {
    static let shared = IsolatedServiceEarlyLog()
    private let lock = NSLock()
    private var ready = false
    private var pending: [(String, String)] = []

    func log(_ tag: String, _ text: String) {
        lock.lock()
        if !ready {
            if pending.count < 200 {
                pending.append((tag, text))
            }
            lock.unlock()
            return
        }
        lock.unlock()
        Logger.shared.log(tag, text)
    }

    func loggerReady() {
        lock.lock()
        ready = true
        let items = pending
        pending = []
        lock.unlock()
        for (tag, text) in items {
            Logger.shared.log(tag, text)
        }
    }
}

func isolatedServiceLoggerReady() {
    IsolatedServiceEarlyLog.shared.loggerReady()
}

private final class IsolatedServiceLogLimiter {
    private struct Window {
        var start: TimeInterval
        var count: Int
        var suppressed: Int
    }

    private let lock = NSLock()
    private let limit: Int
    private let period: TimeInterval
    private var windows: [String: Window] = [:]

    init(limit: Int = 30, period: TimeInterval = 60) {
        self.limit = limit
        self.period = period
    }

    func sink(_ tag: String) -> (String) -> Void {
        return { [weak self] text in self?.log(tag, text) }
    }

    private func log(_ tag: String, _ text: String) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        var window = windows[tag] ?? Window(start: now, count: 0, suppressed: 0)
        var suppressedBefore = 0
        if now - window.start >= period {
            suppressedBefore = window.suppressed
            window = Window(start: now, count: 0, suppressed: 0)
        }
        let allowed = window.count < limit
        if allowed { window.count += 1 } else { window.suppressed += 1 }
        windows[tag] = window
        lock.unlock()
        guard allowed else { return }
        if suppressedBefore > 0 {
            IsolatedServiceEarlyLog.shared.log(tag, "suppressed \(suppressedBefore) lines in the previous \(Int(period)) s")
        }
        IsolatedServiceEarlyLog.shared.log(tag, text)
    }
}

private let isolatedServiceLogLimiter = IsolatedServiceLogLimiter()

private func installIsolatedServiceLogs() {
    DocumentClient.log = isolatedServiceLogLimiter.sink("DocumentService")
    ImageDecodeClient.defaultLog = isolatedServiceLogLimiter.sink("ImageDecodeService")
    MediaDecodeClient.log = isolatedServiceLogLimiter.sink("MediaDecodeService")
    CodeHighlightClient.log = isolatedServiceLogLimiter.sink("CodeHighlightService")
}

private func installLockdownDialogsHooks() {
    var hooks = AppHooks.lockdownDialogs
    hooks.startRadialDust = { panel, host, originView, origin, backdrop, prepareFallback, done in
        guard let panel = panel.appKitView, let host = host.appKitView, let originView = originView.appKitView, let backdrop = backdrop.appKitView else { done(); return {} }
        let effect = RadialDustView(panel: panel, host: host, originView: originView, origin: origin, prepareFallback: prepareFallback)
        effect.start(backdrop: backdrop, completion: done)
        return {
            effect.cancel()
        }
    }
    LockdownDialogsHooks.install(hooks)
}

func installLottieRenderHooks() {
    installLockdownDialogsHooks()
    installIsolatedServiceLogs()
    let log: (String) -> Void = { text in
        IsolatedServiceEarlyLog.shared.log("LottieRender", text)
    }
    LottieRenderPool.install(log: log).prewarm()
    LottieRenderHooks.install(LottieRenderHooks(makeRendererFromData: { data, fitzModifier, maximumOutputSize in
        return LottieRemoteHooks.makeRenderer(data, fitzModifier: fitzModifier, maximumOutputSize: maximumOutputSize)
    }))
}
