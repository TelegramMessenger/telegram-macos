import Foundation
import PlatformServices
import TelegramTheme
import WidgetRenderXPC
import WidgetSandbox

enum TwidgetRemoteRendering {
    #if DEBUG
    static var inProcessFactory: ((_ theme: String, _ width: CGFloat) -> Renderer)?
    #endif

    static var inProcess: ((_ theme: String, _ width: CGFloat) -> Renderer)? {
        #if DEBUG
        return inProcessFactory
        #else
        return nil
        #endif
    }

    static var isAvailable: Bool {
        return RemoteWidgetRenderer.isAvailable
    }

    static var canMake: Bool {
        return isAvailable && Thread.isMainThread && !inServiceBackoff
    }

    static let serviceStateChanged = Notification.Name("TwidgetRemoteRendering.serviceStateChanged")
    static let serviceBackoffStart: TimeInterval = 10
    static let serviceBackoffLimit: TimeInterval = 300
    static let serviceQuietReset: TimeInterval = 600
    private(set) static var serviceBackoffUntil: TimeInterval = 0
    private(set) static var serviceBackoff: TimeInterval = 0
    private static var lastServiceTrip: TimeInterval = -.infinity

    static var inServiceBackoff: Bool {
        return PlatformClock.now < serviceBackoffUntil
    }

    static let breakerInstalled: Void = {
        MainTimeMeter.onServiceTrip = {
            serviceTripped()
        }
    }()

    #if DEBUG
    static func resetServiceBackoffForTests() {
        serviceBackoffUntil = 0
        serviceBackoff = 0
        lastServiceTrip = -.infinity
    }
    #endif

    static func serviceTripped(now: TimeInterval = PlatformClock.now) {
        assert(Thread.isMainThread)
        if now - lastServiceTrip > serviceQuietReset {
            serviceBackoff = 0
        }
        serviceBackoff = serviceBackoff == 0 ? serviceBackoffStart : min(serviceBackoff * 2, serviceBackoffLimit)
        lastServiceTrip = now
        serviceBackoffUntil = now + serviceBackoff
        RemoteWidgetRenderer.dropWarmConnection()
        EnginePool.shared.drain()
        ValidatorPool.shared.drain()
        NotificationCenter.default.post(name: serviceStateChanged, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + serviceBackoff + 0.05) {
            guard !inServiceBackoff else {
                return
            }
            NotificationCenter.default.post(name: serviceStateChanged, object: nil)
            WidgetFeed.shared.setNeedsUpdate()
        }
    }

    static func make(theme: String, width: CGFloat) -> RemoteWidgetRenderer? {
        guard canMake else {
            return nil
        }
        _ = HTMLBubbleMenus.installed
        let renderer = RemoteWidgetRenderer(theme: theme, width: width, selectsTextByDefault: true)
        renderer?.colorMatrix = presentation.contentFilter.flatMatrix
        return renderer
    }

    static let retryDelay: TimeInterval = 2

    static var iconResolver: WidgetAssetResolver = { _ in nil }
}

extension TwidgetRemoteRendering {
    static func prewarm(width: CGFloat) {
        guard canMake, inProcess == nil else {
            return
        }
        RemoteWidgetRenderer.prewarm(width: width)
    }
}

enum TwidgetRemotePrepare {
    private final class Weak {
        weak var state: HTMLBubbleState?

        init(_ state: HTMLBubbleState) {
            self.state = state
        }
    }

    static let limit = 6
    private static var pending: [(state: Weak, appearance: HTMLBubbleAppearance, width: CGFloat)] = []
    private static var prepared: [Weak] = []
    private static var draining = false

    static func enqueue(_ state: HTMLBubbleState, appearance: HTMLBubbleAppearance, width: CGFloat) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak state] in
                if let state = state {
                    enqueue(state, appearance: appearance, width: width)
                }
            }
            return
        }
        TwidgetRemoteRendering.prewarm(width: width)
        pending.removeAll { $0.state.state == nil || $0.state.state === state }
        pending.append((Weak(state), appearance, width))
        drain()
    }

    private static func drain() {
        guard !draining else {
            return
        }
        draining = true
        DispatchQueue.main.async {
            draining = false
            guard !pending.isEmpty else {
                return
            }
            let next = pending.removeFirst()
            if let state = next.state.state, state.prepareRemoteTwidget(appearance: next.appearance, width: next.width) {
                track(state)
            }
            if !pending.isEmpty {
                drain()
            }
        }
    }

    private static func track(_ state: HTMLBubbleState) {
        prepared.removeAll { $0.state == nil || $0.state === state }
        prepared.append(Weak(state))
        while prepared.count > limit {
            prepared.removeFirst().state?.dropRemotePrepared()
        }
    }

    static func forget(_ state: HTMLBubbleState) {
        guard Thread.isMainThread else {
            return
        }
        prepared.removeAll { $0.state == nil || $0.state === state }
    }
}
