import AppAnalytics
import CallVideoLayer
import Foundation
import ColorPalette
import SwiftSignalKit
import LoomUI; import PlatformServices; import Colors
import TelegramCallsCore
import TelegramContext
import InputDataUI

func makeGroupWindow(isStream: Bool) -> CallWindow {
    let size = isStream ? GroupCallTheme.minFullScreenSize : GroupCallTheme.minSize
    var rect = CGRect(origin: CGPoint(x: 100, y: 100), size: size)
    if let screen = Platform.current.screens.main {
        let origin = GroupCallWindowFramePolicy.centeredOrigin(
            screenMinX: Double(screen.frame.minX),
            screenMinY: Double(screen.frame.minY),
            screenWidth: Double(screen.frame.width),
            screenHeight: Double(screen.frame.height),
            windowWidth: Double(size.width),
            windowHeight: Double(size.height),
            backingScale: Double(System.backingScale)
        )
        rect.origin = CGPoint(x: origin.x, y: origin.y)
    }
    return Hosts.current.callWindow(rect, minimum: size, name: "GroupCallWindow5", appearance: darkPalette.appearance)
}

public final class GroupCallWindow {
    public var navigation: LoomNavigationHost?
    public var window: CallWindow
    public init(window: CallWindow) {
        self.window = window
        window.styleForCall()
    }
}

public final class GroupCallContext {
    private let controller: LoomScreenHost?
    private let session: GroupCallLoomSession?
    private let navigation: LoomNavigationHost?
    public let window: GroupCallWindow
    public let call: PresentationGroupCall
    private let presentDisposable = MetaDisposable()
    private let removeDisposable = MetaDisposable()
    private var source: WindowSource?
    private var presentTransition: CallWindowTransition?
    private let analyticsJoinTime: TimeInterval = Analytics.shared.now
    private var analyticsLeft = false

    public init(call: PresentationGroupCall, peerMemberContextsManager: PeerChannelMemberCategoriesContextsManager, window: CallWindow) {
        Analytics.shared.send(AnalyticsEvents.groupCallJoin(kind: call.isConference ? .conference : call.isStream ? .liveStream : .voiceChat))
        self.call = call
        self.window = .init(window: window)
        let data = GroupCallUIController.UIData(call: call, peerMemberContextsManager: peerMemberContextsManager)
        let session = GroupCallLoomSession(data: data, window: window), page = session.makeScreen()
        self.controller = page
        self.session = page == nil ? nil : session
        if let controller = page {
            let navigation = window.hostCall(controller)
            self.navigation = navigation
            self.window.navigation = navigation
            navigation.viewDidAppear(false)
        } else {
            self.navigation = nil
        }
        removeDisposable.set((call.canBeRemoved |> deliverOnMainQueue).start(next: { [weak self] value in
            guard value, let self else { return }
            if !self.analyticsLeft {
                self.analyticsLeft = true
                Analytics.shared.send(AnalyticsEvents.groupCallLeave(duration: AnalyticsValues.CallDuration(bucketing: Int(Analytics.shared.now - self.analyticsJoinTime))))
            }
            self.readyClose(last: true)
        }))
        self.window.window.closeInterceptor = { [weak self] in
            self?.readyClose()
            return true
        }
    }

    deinit {
        presentDisposable.dispose()
        removeDisposable.dispose()
        if !Thread.isMainThread {
            let interface = (controller, session, navigation, window, presentTransition)
            DispatchQueue.main.async { withExtendedLifetime(interface) {} }
        }
    }

    public func present(source: WindowSource? = nil) {
        guard let controller else { return }
        presentDisposable.set((controller.ready.get() |> take(1)).start(completed: { [weak self] in
            self?.readyPresent(source: source)
        }))
    }

    private func readyClose(last: Bool = false) {
        if window.window.isFullScreen {
            window.window.afterFullScreen { [weak self] in self?.invikeClose(last: last) }
        } else {
            invikeClose(last: last || GroupCallScreenUIHooks.shared.getCrossAccountGroupCall(call.sharedContext) == nil)
        }
    }

    private func invikeClose(last: Bool) {
        if last, callSlot(GroupCallScreenUIHooks.shared.getCrossAccountGroupCall(call.sharedContext), removing: self) == nil {
            GroupCallScreenUIHooks.shared.updateCurrentGroupCallValue(call.sharedContext, nil)
        }
        LoomModals.closeAll(in: window.window)
        navigation?.viewWillDisappear(false)
        presentTransition?.cancel()
        presentTransition = nil
        var retained: GroupCallWindow? = window
        let clearIfLast = {
            if last {
                retained?.window.detachCall()
                retained?.navigation = nil
            }
            retained = nil
        }
        if window.window.isVisible, let navigation {
            window.window.dismissCall(CallWindowTransition.self, navigation, source: last ? source : nil, completion: clearIfLast)
        } else {
            clearIfLast()
        }
        navigation?.viewDidDisappear(false)
    }

    public func leave() { _ = call.sharedContext.endGroupCall(terminate: false).start() }

    public func leaveSignal() -> Signal<Bool, NoError> {
        session?.disableSounds = true
        return call.sharedContext.endGroupCall(terminate: false)
    }

    private func readyPresent(source: WindowSource?) {
        GroupCallScreenUIHooks.shared.updateCurrentGroupCallValue(call.sharedContext, self)
        guard presentTransition == nil, let navigation else { return }
        let window = self.window.window
        if navigation.view.window !== window { self.source = source }
        presentTransition = window.presentCall(CallWindowTransition.self, navigation, source: source) { [weak self] in
            self?.presentTransition = nil
        }
    }
}

public func applyGroupCallResult(_: any SharedAccountContextProtocol, _ result: GroupCallContext) {
    assert(Thread.isMainThread)
    GroupCallScreenUIHooks.shared.showGroupCall(result.call.sharedContext, result)
    result.present(source: Hosts.current.sourceUnderCursor(fits: CallWindowTransition.fits))
}
