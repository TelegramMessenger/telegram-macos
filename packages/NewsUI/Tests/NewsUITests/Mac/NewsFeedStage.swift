import AppKit
import LoomCore
@_spi(LoomBench) import LoomUI
import XCTest

final class NewsFeedStage {
    let view: LoomView
    private let window: NSWindow
    private var clock: TimeInterval = 0

    init(document: Document, context: LoomUIContext, size: CGSize) {
        LoomView.framesIgnoreOcclusion = true
        let frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view = LoomView(document: document, frame: frame, native: context, trust: .app)
        window.contentView?.addSubview(view)
    }

    deinit { window.close() }

    func start(at time: TimeInterval) {
        clock = time
        view.setGlideReplayClock { [unowned self] in clock }
    }

    func step(_ interval: TimeInterval) {
        clock += interval
        view.stepGlideReplay(interval)
    }

    func glides(_ scroll: Element) -> Bool {
        view.scrollContentLayers(of: scroll).first?.animation(forKey: LoomView.glideAnimationKey) != nil
    }

    func shown(_ scroll: Element) -> CGFloat {
        guard let content = view.scrollContentLayers(of: scroll).first else { return scroll.scrollOffset.y }
        return -(content.presentation()?.position.y ?? content.position.y)
    }

    func wheel(_ delta: Int32, phase: Int64, momentum: Int64, on scroll: Element, at point: CGPoint?) throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        event.timestamp = CGEventTimestamp(clock * 1e9)
        var converted = try XCTUnwrap(NSEvent(cgEvent: event))
        if abs(converted.timestamp - clock) > 0.001 {
            var info = mach_timebase_info()
            mach_timebase_info(&info)
            event.timestamp = CGEventTimestamp(clock * 1e9 * Double(info.denom) / Double(info.numer))
            converted = try XCTUnwrap(NSEvent(cgEvent: event))
        }
        if let point {
            view.scrollWheel(with: converted, at: point)
        } else {
            view.scrollWheel(with: converted, scrolling: scroll)
        }
    }
}
