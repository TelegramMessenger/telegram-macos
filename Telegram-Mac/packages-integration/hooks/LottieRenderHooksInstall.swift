import Cocoa
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import LottieRenderXPC
import DocumentXPC
import ImageDecodeXPC
import MediaDecodeXPC
import CodeHighlightXPC

extension LottieRemoteRenderer: @retroactive LottieFrameRenderer {}
extension LottieRemoteRenderer: @retroactive LottieRendererBridge {}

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

func installLottieRenderHooks() {
    installIsolatedServiceLogs()
    let log: (String) -> Void = { text in
        IsolatedServiceEarlyLog.shared.log("LottieRender", text)
    }
    LottieRenderPool.install(log: log)?.prewarm()
    LottieRenderHooks.install(LottieRenderHooks(makeRenderer: { json in
        return makeAppLottieRenderer(json)
    }, makeRendererFromData: { data, fitzModifier, maximumOutputSize in
        return makeAppLottieRenderer(data, fitzModifier: fitzModifier, maximumOutputSize: maximumOutputSize)
    }))
}

func makeAppLottieRenderer(_ json: String) -> LottieRemoteRenderer? {
    return LottieRenderPool.shared?.makeRenderer(json: json)
}

func makeAppLottieRenderer(_ data: Data, color: NSColor? = nil, fitzModifier: Int32? = nil, maximumOutputSize: Int = 8 * 1024 * 1024) -> LottieRemoteRenderer? {
    let color = color.map { $0.usingColorSpace(.deviceRGB) ?? .black }
    let options = LottieRenderOptions(fitzModifier: fitzModifier, color: color.map { [Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent)] }, maximumOutputSize: maximumOutputSize)
    return LottieRenderPool.shared?.makeRenderer(data: data, options: options)
}
