import Foundation; import LoomCore
import LoomUI
import LoomAppKit; import Colors

final class LoomHostState {
    static let longestOpening: CFTimeInterval = 1
    var responder: NSKeyValueObservation?
    weak var pressWindow: Window?
    let pressOwner = NSObject()
    var openingObserver: CFRunLoopObserver?
    var opening: (started: CFTimeInterval, ends: CFTimeInterval)?

    deinit {
        pressWindow?.removeAllHandlers(for: pressOwner)
        if let openingObserver { CFRunLoopRemoveObserver(CFRunLoopGetMain(), openingObserver, .commonModes) }
    }
}

extension LoomScreenController {
    private var openingSlot: String? { meta["openingState"]?.asString }
    private var focusSlot: String? { meta["focusState"]?.asString }
    private var pressFocusSlot: String? { meta["pressFocusState"]?.asString }

    private func writeHostState(_ slot: String, _ value: Value) {
        if let runtime = loomView?.runtime, runtime.value(of: slot) != value { runtime.set(slot, value) }
    }

    func syncScrollElasticity() {
        guard meta["scrollElasticity"] != nil || meta["scrollElasticityState"] != nil else { return }
        let name = meta["scrollElasticityState"]?.asString.flatMap { slotValue($0)?.asString }.flatMap { $0.isEmpty ? nil : $0 } ?? meta["scrollElasticity"]?.asString
        let next: LoomScrollElasticity = name == "none" ? .none : .automatic
        if scrollElasticity != next { scrollElasticity = next }
    }

    func syncInsetsState() {
        guard let slot = meta["insetsState"]?.asString, let scroll = loomView?.firstScroll() else { return }
        writeHostState(slot, .record(["top": .double(Double(scroll.contentInsetTop)), "bottom": .double(Double(scroll.contentInsetBottom))]))
    }

    func followOpening() {
        guard openingSlot != nil, hostState.opening == nil, hostState.openingObserver == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, 1_999_999) { [weak self] observer, _ in
            if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
            guard let self else { return }
            hostState.openingObserver = nil
            guard isLoaded(), view.window != nil else { return }
            view.layoutSubtreeIfNeeded()
            let now = ProcessInfo.processInfo.systemUptime
            publishOpening(started: now, ends: LoomModalMorph.reduceMotion() ? now : transitionEnd(from: now))
        }
        hostState.openingObserver = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func shortenOpening(closing: Bool = false) {
        guard openingSlot != nil, let opening = hostState.opening else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now < opening.ends else { return }
        let ends = closing ? now : min(opening.ends, transitionEnd(from: now))
        if opening.ends - ends > 0.02 { publishOpening(started: opening.started, ends: ends) }
    }

    private func publishOpening(started: CFTimeInterval, ends: CFTimeInterval) {
        guard let slot = openingSlot else { return }
        hostState.opening = (started, ends)
        writeHostState(slot, .record(["pending": .bool(false), "started": .double(started), "ends": .double(ends), "remaining": .double(ends - started)]))
        if let loomView, loomView.hasPendingUpdate { loomView.updateNow() }
    }

    private func transitionEnd(from now: CFTimeInterval) -> CFTimeInterval {
        var end = now, current = Optional(view)
        while let ancestor = current {
            if let layer = ancestor.layer {
                for key in layer.animationKeys() ?? [] {
                    guard let animation = layer.animation(forKey: key), animation.repeatCount == 0, animation.repeatDuration == 0, !animation.autoreverses, animation.speed > 0 else { continue }
                    let begin = animation.beginTime > 0 ? layer.convertTime(animation.beginTime, to: nil) : now
                    end = max(end, begin + animation.duration / Double(animation.speed))
                }
            }
            current = ancestor.superview
        }
        return min(end, now + LoomHostState.longestOpening)
    }

    func followFocus() {
        guard focusSlot != nil || pressFocusSlot != nil, let window = view.window as? Window else { return }
        if focusSlot != nil {
            hostState.responder = window.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.syncFocusState() }
            }
            syncFocusState()
        }
        guard pressFocusSlot != nil else { return }
        hostState.pressWindow?.removeAllHandlers(for: hostState.pressOwner)
        hostState.pressWindow = window
        window.set(mouseHandler: { [weak self] event in self?.pressFocus(in: event.hostWindow); return .rejected }, with: hostState.pressOwner, for: .mouseDown, priority: .supreme)
        window.set(mouseHandler: { [weak self] _ in self?.releaseFocus(); return .rejected }, with: hostState.pressOwner, for: .mouseUp, priority: .supreme)
    }

    func pressFocus(in window: PlatformWindow?) {
        guard let slot = pressFocusSlot, let loomView else { return }
        writeHostState(slot, .string(window === loomView.window ? loomView.focusedFieldId ?? "" : ""))
    }

    func releaseFocus() {
        guard let slot = pressFocusSlot, loomView != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.writeHostState(slot, .string("")) }
    }

    func stopFollowingFocus() {
        guard focusSlot != nil || pressFocusSlot != nil else { return }
        hostState.responder = nil
        hostState.pressWindow?.removeAllHandlers(for: hostState.pressOwner)
        hostState.pressWindow = nil
        if let slot = focusSlot { writeHostState(slot, .string("")) }
        if let slot = pressFocusSlot { writeHostState(slot, .string("")) }
    }

    private func syncFocusState() {
        if let slot = focusSlot, hostState.responder != nil, let loomView { writeHostState(slot, .string(loomView.focusedFieldId ?? "")) }
    }
}
