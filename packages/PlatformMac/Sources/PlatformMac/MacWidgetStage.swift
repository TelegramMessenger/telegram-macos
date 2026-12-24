import AppKit
import PlatformServices

final class MacWidgetStage: PlatformWidgetStage {
    let content: PlatformHost
    var window: PlatformWindow { nativeWindow }
    var rootLayer: AnyObject? { container.layer }
    var contentFrame: CGRect { content.frame }

    private let nativeWindow: NSWindow
    private let container: MacSnapshotHost
    private let origin: CGPoint

    init?(content: PlatformHost, origin: CGPoint, canvasSize: CGSize, scale: CGFloat) {
        let frame = CGRect(origin: origin, size: canvasSize)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.animationBehavior = .none
        window.collectionBehavior = [.transient, .ignoresCycle, .stationary]
        guard let container = window.contentView else {
            return nil
        }
        container.wantsLayer = true
        container.layer?.masksToBounds = false
        window.setFrameOrigin(origin)
        window.orderFrontRegardless()
        container.attachSlot(content, below: nil)
        self.content = content
        self.origin = origin
        self.nativeWindow = window
        self.container = container
        applyCanvas(size: canvasSize, scale: scale)
    }

    func applyCanvas(size: CGSize, scale: CGFloat) {
        nativeWindow.setContentSize(size)
        nativeWindow.setFrameOrigin(origin)
        container.frame = CGRect(origin: .zero, size: nativeWindow.contentLayoutRect.size)
        Platform.current.compositor.batch(animated: false) {
            container.layer?.sublayerTransform = CATransform3DConcat(CATransform3DMakeScale(scale, -scale, 1), CATransform3DMakeTranslation(0, size.height * scale, 0))
        }
    }

    func setContentFrame(_ frame: CGRect) {
        content.frame = frame
    }

    func windowPoint(_ point: CGPoint) -> CGPoint {
        let local = content.isFlipped ? point : CGPoint(x: point.x, y: content.bounds.height - point.y)
        return content.point(local, toHost: nil)
    }

    func hit(_ point: CGPoint) -> PlatformHost? {
        return content.host(at: container.point(point, fromHost: nil)) ?? container.host(at: point)
    }

    func event(_ pointer: PlatformStagePointer) -> PlatformInputEvent? {
        let flags = NSEvent.ModifierFlags(rawValue: pointer.modifiers.rawValue)
        if pointer.kind == .mouseExited {
            return NSEvent.enterExitEvent(with: .mouseExited, location: pointer.location, modifierFlags: flags, timestamp: PlatformClock.now, windowNumber: nativeWindow.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
        }
        return NSEvent.EventType(pointer.kind).flatMap {
            NSEvent.mouseEvent(with: $0, location: pointer.location, modifierFlags: flags, timestamp: PlatformClock.now, windowNumber: nativeWindow.windowNumber, context: nil, eventNumber: 0, clickCount: pointer.clickCount, pressure: pointer.pressure)
        }
    }

    func event(_ scroll: PlatformStageScroll) -> PlatformInputEvent? {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: scroll.isPrecise ? .pixel : .line, wheelCount: 2, wheel1: scroll.wholeDeltaY, wheel2: scroll.wholeDeltaX, wheel3: 0) else {
            return nil
        }
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: scroll.deltaY)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: scroll.deltaX)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: scroll.deltaY)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: scroll.deltaX)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(scroll.phase))
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(scroll.momentumPhase))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: scroll.isPrecise ? 1 : 0)
        let place = nativeWindow.frame.origin
        event.location = CGPoint(x: place.x + scroll.location.x, y: (Platform.current.screens.primary?.frame.height ?? 0) - (place.y + scroll.location.y))
        return NSEvent(cgEvent: event)
    }

    func close() {
        content.removeFromSuperview()
        nativeWindow.orderOut(nil)
        nativeWindow.close()
    }
}
