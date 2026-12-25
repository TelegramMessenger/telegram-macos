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

    var fullScreen: Signal<Bool, NoError> { full.get() }
    var unoccluded: Signal<Bool, NoError> { exposure }

    override func fullScreenChanged(_ isFull: Bool) {
        full.set(isFull)
        guard !isFull else { return }
        let action = exitedFullScreen
        exitedFullScreen = nil
        action?()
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

    func open(_ content: LoomHost, source: WindowSource?, attach: @escaping () -> Void, completion: @escaping () -> Void) -> CallWindowTransition? {
        guard let view = Self.view(of: content) else { return nil }
        return arrive(CallWindowTransition.self, view, attach: attach, completion: completion)
    }

    func fold(_ content: LoomHost, source: WindowSource?, completion: @escaping () -> Void) {
        guard let view = Self.view(of: content) else { return }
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
    window.setFrame(CallWindowGeometry.centred(size, in: visible) { $0.rounded(.down) }, display: false)
    window.minSize = size
    return window
}
