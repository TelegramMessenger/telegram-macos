#if os(macOS)
import Foundation
import LoomCore
import LoomUI
import PlatformServices

public extension AnalyticsScreenTracker {
    static func screen(for controller: LoomController) -> AnalyticsScreen? {
        if let id = controller.analyticsScreenId {
            return AnalyticsScreen(rawValue: id)
        }
        var name = String(describing: type(of: controller))
        if let generic = name.firstIndex(of: "<") {
            name = String(name[..<generic])
        }
        return AnalyticsCoverage.screenForClass[name]
    }

    func willAppear(_ controller: LoomController) {
        guard let analytics = analytics else { return }
        analytics.policy.sync {
            prepareContext(controller)
            presenting.insert(ObjectIdentifier(controller))
        }
    }

    internal func contextChanged(_ controller: LoomController) {
        guard let analytics = analytics else { return }
        analytics.policy.sync {
            let id = ObjectIdentifier(controller)
            guard presenting.contains(id) else { return }
            prepareContext(controller)
            visible.removeValue(forKey: id)
            order.removeAll { $0 == id }
        }
    }

    private func prepareContext(_ controller: LoomController) {
        guard let analytics = analytics else { return }
        if controller.analyticsContext == nil, controller.analyticsScope == nil, analytics.policy.hasExclusions {
            controller.analyticsContext = analytics.excludedContext()
        }
        let id = ObjectIdentifier(controller)
        let context = controller.analyticsContext
        contexts[id] = context
        let excluded = context.map { $0.isExcluded || $0.policy !== analytics.policy } ?? false
        analytics.policy.setExcluded(excluded || controller.analyticsPeer == .secretChat || Self.screen(for: controller)?.isAnalyticsExcluded == true, owner: id)
    }

    func didAppear(_ controller: LoomController) {
        willAppear(controller)
        let peerType = controller.analyticsPeerType.flatMap(AnalyticsValues.PeerType.init(rawValue:))
        if peerType == .secretChat {
            analytics?.setExcluded(true, owner: controller)
            return
        }
        guard let screen = AnalyticsScreenTracker.screen(for: controller) else { return }
        show(ObjectIdentifier(controller), screen: screen, peerType: peerType, scope: controller.analyticsScope, context: controller.analyticsContext)
    }

    func didDisappear(_ controller: LoomController) {
        hide(ObjectIdentifier(controller))
    }
}

private enum AnalyticsScopeKey: LoomControllerAttachmentKey { typealias Value = AnalyticsScope }

public extension LoomController {
    var analyticsScope: AnalyticsScope? {
        get { self[attachment: AnalyticsScopeKey.self] }
        set { self[attachment: AnalyticsScopeKey.self] = newValue }
    }

    var analyticsScreen: AnalyticsScreen? {
        get {
            return analyticsScreenId.flatMap(AnalyticsScreen.init(rawValue:))
        }
        set {
            analyticsScreenId = newValue?.rawValue
        }
    }

    var analyticsPeer: AnalyticsValues.PeerType? {
        get {
            return analyticsPeerType.flatMap(AnalyticsValues.PeerType.init(rawValue:))
        }
        set {
            analyticsPeerType = newValue?.rawValue
        }
    }
}

private enum AnalyticsContextKey: LoomControllerAttachmentKey { typealias Value = AnalyticsContext }

public extension LoomController {
    var analyticsContext: AnalyticsContext? {
        get { self[attachment: AnalyticsContextKey.self] }
        set {
            let previous = analyticsContext
            self[attachment: AnalyticsContextKey.self] = newValue
            previous?.analytics?.screens.contextChanged(self)
            if previous?.analytics !== newValue?.analytics {
                newValue?.analytics?.screens.contextChanged(self)
            }
        }
    }
}

public enum AnalyticsLifecycle {
    public static func install() {
        ViewControllerLifecycleHooks.willAppear = { controller in
            Analytics.shared.screens.willAppear(controller)
        }
        ViewControllerLifecycleHooks.didAppear = { controller in
            Analytics.shared.screens.didAppear(controller)
        }
        ViewControllerLifecycleHooks.didDisappear = { controller in
            Analytics.shared.screens.didDisappear(controller)
        }
        ViewControllerLifecycleHooks.didDeinit = { id in
            Analytics.shared.screens.didDeinit(id)
        }
    }
}
#endif
