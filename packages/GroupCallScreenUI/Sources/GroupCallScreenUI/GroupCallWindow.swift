import AppAnalytics
import CallVideoLayer
import Cocoa
import ColorPalette
import SwiftSignalKit
import LoomAppKit; import Colors
import TelegramCallsCore
import TelegramContext
import InputDataUI

func makeGroupWindow(isStream: Bool) -> Window {
    let size = isStream ? GroupCallTheme.minFullScreenSize : GroupCallTheme.minSize
    var rect = NSRect(origin: NSPoint(x: 100, y: 100), size: size)
    if let screen = Platform.current.screens.main {
        rect.origin = NSPoint(
            x: screen.frame.minX + floorToScreenPixels(System.backingScale, (screen.frame.width - size.width) / 2),
            y: screen.frame.minY + floorToScreenPixels(System.backingScale, (screen.frame.height - size.height) / 2)
        )
    }
    let window = Window(contentRect: rect, styleMask: [.fullSizeContentView, .borderless, .miniaturizable, .closable, .titled, .resizable], backing: .buffered, defer: true)
    window.minSize = size
    window.name = "GroupCallWindow5"
    window.acceptFirstMouse = false
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.animationBehavior = .alertPanel
    window.isReleasedWhenClosed = false
    window.isMovableByWindowBackground = true
    window.level = .normal
    window.appearance = darkPalette.appearance.nsAppearance
    window.initSaver()
    if window.frame.width < rect.width || window.frame.height < rect.height {
        window.setFrame(rect, display: true)
    }
    return window
}

public final class GroupCallWindow {
    public var navigation: LoomNavigationHost?
    public var window: Window
    public init(window: Window) {
        self.window = window
        window.isOpaque = true
        window.level = .normal
        window.applyChrome(.standard)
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
    private var source: CallWindowSource?
    private var presentTransition: CallWindowTransition?
    private let analyticsJoinTime: TimeInterval = Analytics.shared.now
    private var analyticsLeft = false

    public init(call: PresentationGroupCall, peerMemberContextsManager: PeerChannelMemberCategoriesContextsManager, window: Window) {
        Analytics.shared.send(AnalyticsEvents.groupCallJoin(kind: call.isConference ? .conference : call.isStream ? .liveStream : .voiceChat))
        self.call = call
        self.window = .init(window: window)
        let data = GroupCallUIController.UIData(call: call, peerMemberContextsManager: peerMemberContextsManager)
        let session = GroupCallLoomSession(data: data, window: window), page = session.makeScreen()
        self.controller = page
        self.session = page == nil ? nil : session
        if let controller = page {
            let navigation = LoomNavigationHost(LoomScreenHost.self, controller, window)
            navigation._frameRect = NSMakeRect(0, 0, window.frame.width, window.frame.height)
            navigation.alwaysAnimate = true
            navigation.viewWillAppear(false)
            self.navigation = navigation
            window.animationBehavior = .none
            let content = navigation.view
            if window.isVisible { attachContent(content) }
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

    public func present(source: CallWindowSource? = nil) {
        guard let controller else { return }
        presentDisposable.set((controller.ready.get() |> take(1)).start(completed: { [weak self] in
            self?.readyPresent(source: source)
        }))
    }

    private func attachContent(_ newView: NSView) {
        let window = self.window.window
        newView.layer?.cornerRadius = 20
        if #available(macOS 10.15, *) { newView.layer?.cornerCurve = .continuous }
        newView.alphaValue = 1.0
        newView.frame = window.contentView?.frame ?? .zero
        window.contentView = newView
    }

    private func readyClose(last: Bool = false) {
        if window.window.isFullScreen {
            window.window.toggleFullScreen(nil)
            window.window._windowDidExitFullScreen = { [weak self] in self?.invikeClose(last: last) }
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
                retained?.window.contentView?.removeFromSuperview()
                retained?.window.contentView = nil
                retained?.navigation = nil
            }
            retained = nil
        }
        if window.window.isVisible, let navigation {
            CallWindowTransition.dismiss(window: window.window, content: navigation.view, source: last ? source : nil, cornerRadius: 20, completion: clearIfLast)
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

    private func readyPresent(source: CallWindowSource?) {
        GroupCallScreenUIHooks.shared.updateCurrentGroupCallValue(call.sharedContext, self)
        guard presentTransition == nil, let navigation else { return }
        let window = self.window.window
        let content = navigation.view
        if content.window !== window { self.source = source }
        window.alphaValue = 1
        presentTransition = CallWindowTransition.present(window: window, content: content, source: source, cornerRadius: 20, attach: { [weak self] in
            self?.attachContent(content)
        }, completion: { [weak self] in
            self?.presentTransition = nil
        })
    }
}

public func applyGroupCallResult(_: any SharedAccountContextProtocol, _ result: GroupCallContext) {
    assert(Thread.isMainThread)
    GroupCallScreenUIHooks.shared.showGroupCall(result.call.sharedContext, result)
    result.present(source: CallWindowSource.underCursor())
}
