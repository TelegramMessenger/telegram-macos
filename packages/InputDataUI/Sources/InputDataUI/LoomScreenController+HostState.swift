import Foundation; import LoomCore
import LoomUI
import PlatformServices; import Colors

final class LoomHostState {
    static let longestOpening: CFTimeInterval = 1
    var focus: PlatformObservation?
    var field: String?
    weak var page: LoomView?
    weak var pressWindow: HandlerWindow?
    var stopOpening: (() -> Void)?
    var opening: (started: CFTimeInterval, ends: CFTimeInterval)?

    deinit {
        pressWindow?.removeAllHandlers(for: self)
        stopOpening?()
    }
}

extension LoomScreenController {
    private var openingSlot: String? { meta["openingState"]?.asString }
    private var focusSlot: String? { meta["focusState"]?.asString }
    private var pressFocusSlot: String? { meta["pressFocusState"]?.asString }

    private func writeHostState(_ slot: String, _ value: Value) {
        if let pageClient = loomView, pageClient.value(of: slot) != value { pageClient.set(slot, value) }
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
        guard openingSlot != nil, hostState.opening == nil, hostState.stopOpening == nil else { return }
        hostState.stopOpening = Hosts.current.beforeCommit { [weak self] in
            guard let self else { return }
            hostState.stopOpening = nil
            guard isLoaded(), view.window != nil else { return }
            Hosts.current.layOut(view)
            let now = PlatformClock.now
            publishOpening(started: now, ends: LoomModalMorph.reduceMotion() ? now : transitionEnd(from: now))
        }
    }

    func shortenOpening(closing: Bool = false) {
        guard openingSlot != nil, let opening = hostState.opening else { return }
        let now = PlatformClock.now
        guard now < opening.ends else { return }
        let ends = closing ? now : min(opening.ends, transitionEnd(from: now))
        if opening.ends - ends > 0.02 { publishOpening(started: opening.started, ends: ends) }
    }

    private func publishOpening(started: CFTimeInterval, ends: CFTimeInterval) {
        guard let slot = openingSlot else { return }
        hostState.opening = (started, ends)
        writeHostState(slot, .record(["pending": .bool(false), "started": .double(started), "ends": .double(ends), "remaining": .double(ends - started)]))
        if let platformView, platformView.hasPendingUpdate { platformView.updateNow() }
    }

    private func transitionEnd(from now: CFTimeInterval) -> CFTimeInterval {
        min(Hosts.current.transitionEnd(of: view, from: now), now + LoomHostState.longestOpening)
    }

    func followFocus() {
        guard let window = view.window as? HandlerWindow else { return }
        if focusSlot != nil {
            hostState.focus = window.observeFocus { [weak self] in
                DispatchQueue.main.async { self?.syncFocusState() }
            }
            syncFocusState()
        }
        hostState.pressWindow?.removeAllHandlers(for: hostState)
        hostState.pressWindow = window
        window.set(.mouseDown, with: hostState, priority: .supreme) { [weak self] event in self?.pressFocus(in: event.hostWindow); return .rejected }
        window.set(.mouseUp, with: hostState, priority: .supreme) { [weak self] _ in self?.releaseFocus(); return .rejected }
    }

    func pressFocus(in window: PlatformWindow?) {
        guard let loomView else { return }
        let focused = window === loomView.window ? loomView.focusedFieldId : nil
        if window === loomView.window, let page = Self.typingPage(in: loomView) { (hostState.page, hostState.field) = (page, page.focusedFieldId) }
        if let slot = pressFocusSlot { writeHostState(slot, .string(focused ?? "")) }
    }

    private static func typingPage(in host: LoomPlatformView) -> LoomView? {
        (host as? LoomView).flatMap { $0.focusedFieldId == nil ? nil : $0 } ?? host.subviews.lazy.compactMap { typingPage(in: $0) }.first
    }

    var keptField: LoomPlatformResponder? {
        guard let id = hostState.field, let page = hostState.page, let loomView, page.isDescendant(of: loomView), !page.isHiddenOrHasHiddenAncestor, LoomInputLookup.element(id: id, in: page.runtime.root)?.style.disabled == false else { return nil }
        return page.textInputResponder(id: id)
    }

    func releaseFocus() {
        guard let slot = pressFocusSlot, loomView != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.writeHostState(slot, .string("")) }
    }

    func stopFollowingFocus() {
        hostState.focus = nil
        hostState.pressWindow?.removeAllHandlers(for: hostState)
        hostState.pressWindow = nil
        if let slot = focusSlot { writeHostState(slot, .string("")) }
        if let slot = pressFocusSlot { writeHostState(slot, .string("")) }
    }

    private func syncFocusState() {
        if let slot = focusSlot, hostState.focus != nil, let loomView { writeHostState(slot, .string(loomView.focusedFieldId ?? "")) }
    }
}
