#if !canImport(Darwin)
import CallVideoCore
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation
import LoomSignalBridge
import LoomUI
import PlatformServices
import SwiftSignalKit

class PortableCallWindow: PortableWindow, PeerCallWindow {
    var isPinned = false
    private let full = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var exitedFullScreen: (() -> Void)?
    private var unzoomed: CGRect?
    private var attached: [PortableCallWindow] = []

    var hasTypedText: Bool { false }
    var fullScreen: Signal<Bool, NoError> { full.get() }
    var unoccluded: Signal<Bool, NoError> { exposure }

    override func fullScreenChanged(_ isFull: Bool) {
        full.set(isFull)
        guard !isFull else { return }
        let action = exitedFullScreen
        exitedFullScreen = nil
        action?()
    }

    override func shownChanged(_ isShown: Bool) {
        super.shownChanged(isShown)
        for child in attached { isShown ? child.orderFront(nil) : child.orderOut(nil) }
    }

    override func close() {
        super.close()
        if !isVisible { attached.forEach { $0.close() } }
    }

    func performZoom(_ sender: Any?) {
        if let previous = unzoomed {
            unzoomed = nil
            setFrame(previous, display: true)
        } else if let screen = visibleScreenFrame {
            unzoomed = frame
            setFrame(screen, display: true)
        }
    }

    func styleForCall() { isPinned = false }

    func hostCall(_ page: LoomScreenHost) -> LoomNavigationHost {
        let navigation = LoomNavigationHost(LoomScreenHost.self, page, self)
        navigation._frameRect = CGRect(origin: .zero, size: frame.size)
        navigation.alwaysAnimate = true
        navigation.viewWillAppear(false)
        if isVisible { attachCall(navigation) }
        return navigation
    }

    private func attachCall(_ content: LoomScreenHost) {
        content.view.cornerRadius = 20
        content.view.alphaValue = 1
        fill(with: content.view)
    }

    func detachCall() { root.subviews.forEach { $0.removeFromSuperview() } }

    func contentPoint(of event: PlatformInputEvent) -> CGPoint? {
        root.subviews.first.map { $0.convert(event.locationInWindow, from: nil) }
    }

    func afterFullScreen(_ action: @escaping () -> Void) {
        exitedFullScreen = action
        toggleFullScreen(nil)
    }

    func presentCall<Flight: LoomWindowFlight>(_ flight: Flight.Type, _ content: LoomScreenHost, source: (any WindowSource)?, completion: @escaping () -> Void) -> Flight? {
        arrive(flight, content.view, attach: { [weak self] in self?.attachCall(content) }, completion: completion)
    }

    func dismissCall<Flight: LoomWindowFlight>(_ flight: Flight.Type, _ content: LoomScreenHost, source: (any WindowSource)?, completion: @escaping () -> Void) {
        leave(content.view, completion: completion)
    }

    func comeForward() {
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }

    func mount(_ content: LoomHost) {
        guard let view = content as? LoomHostView ?? (content as? LoomController)?.view else { return }
        fill(with: view)
    }

    func observeResize(_ changed: @escaping () -> Void) -> PlatformObservation {
        let observer = NotificationCenter.default.addObserver(forName: LoomHostView.frameDidChangeNotification, object: root, queue: nil) { _ in changed() }
        return PlatformBlockObservation { NotificationCenter.default.removeObserver(observer) }
    }

    func open(_ content: LoomHost, source: WindowSource?, attach: @escaping () -> Void, completion: @escaping () -> Void) -> CallWindowTransition? {
        guard let view = content as? LoomHostView ?? (content as? LoomController)?.view else { return nil }
        return arrive(CallWindowTransition.self, view, attach: attach, completion: completion)
    }

    func fold(_ content: LoomHost, source: WindowSource?, completion: @escaping () -> Void) {
        guard let view = content as? LoomHostView ?? (content as? LoomController)?.view else { return }
        leave(view, completion: completion)
    }

    private func arrive<Flight: LoomWindowFlight>(_ flight: Flight.Type, _ view: LoomHostView, attach: @escaping () -> Void, completion: @escaping () -> Void) -> Flight? {
        if view.window === self {
            comeForward()
            completion()
            return nil
        }
        view.removeFromSuperview()
        attach()
        comeForward()
        return flight.begin(animate: { done in
            view.fade(from: 0, to: 1, LoomAnimationTiming(kind: .timing("easeOut"), duration: 0.2, delay: 0)) { _ in done() }
        }, cancel: {
            view.alphaValue = 1
        }, completion: completion)
    }

    private func leave(_ view: LoomHostView, completion: @escaping () -> Void) {
        guard isVisible else {
            orderOut(nil)
            completion()
            return
        }
        view.fade(from: view.shownOpacity, to: 0, LoomAnimationTiming(kind: .timing("easeOut"), duration: 0.15, delay: 0)) { [weak self] _ in
            self?.orderOut(nil)
            view.alphaValue = 1
            completion()
        }
    }

    func deliver(_ event: LoomInputEvent) { _ = send(event) }
    func setAccessibilityTitle(_ title: String?) { self.title = title ?? "" }

    func attach(_ child: DesktopWindow) {
        guard let child = child as? PortableCallWindow, !attached.contains(where: { $0 === child }) else { return }
        attached.append(child)
        if isVisible { child.orderFront(nil) }
    }

    func detach(_ child: DesktopWindow) { attached.removeAll { $0 === child } }

    func makeOverlay(_ content: LoomHost?, size: CGSize) -> DesktopWindow {
        let window = PortableCallWindow(size: size)
        window.isVisible = false
        content.map(window.mount)
        return window
    }

    func makeBrowser(_ frame: CGRect) -> BrowserWindow {
        let window = PortableBrowserWindow(size: frame.size)
        window.isVisible = false
        window.setFrame(frame, display: false)
        window.minSize = frame.size
        window.modalInset = 10
        return window
    }
}

final class PortableBrowserWindow: PortableCallWindow, BrowserWindow {
    private var observation: PlatformObservation?

    func host(_ content: LoomHost, resized: @escaping (CGSize) -> Void) {
        guard let view = content as? LoomHostView ?? (content as? LoomController)?.view else { return }
        if view.window !== self { fill(with: view) }
        observation?.cancel()
        observation = observeResize { [weak view] in view.map { resized($0.bounds.size) } }
        resized(view.bounds.size)
    }
}

public func screenCallWindow(_ rect: CGRect, minimum: CGSize, name: String, appearance: PlatformAppearance) -> CallWindow {
    let window = PortableCallWindow(size: rect.size)
    window.isVisible = false
    window.setFrame(rect, display: false)
    (window.name, window.minSize) = (name, minimum)
    return window
}

public func peerCallWindow(_ size: CGSize) -> PeerCallWindow {
    let visible = (Platform.current.screens.main ?? Platform.current.screens.primary)?.visibleFrame ?? CGRect(origin: .zero, size: size)
    let window = PortableCallWindow(size: size)
    window.isVisible = false
    window.setFrame(CGRect(x: (visible.minX + (visible.width - size.width) / 2).rounded(.down), y: (visible.minY + (visible.height - size.height) / 2).rounded(.down),
                           width: size.width, height: size.height), display: false)
    window.minSize = size
    return window
}
#endif
