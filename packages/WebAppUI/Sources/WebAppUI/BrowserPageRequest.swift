import SwiftSignalKit
import LoomAppKit

class BrowserPageRequest<Phase: Equatable> {
    private(set) weak var window: Window?
    let canPresent: () -> Bool
    let disposable = MetaDisposable()
    var dismissPrompt: (() -> Void)?
    var phase: Phase
    private(set) var cancelled = false
    private let terminalPhase: Phase
    private let recheckAfterPresentation: Bool

    init(window: Window, canPresent: @escaping () -> Bool,
         phase: Phase, terminalPhase: Phase, recheckAfterPresentation: Bool = true) {
        self.window = window
        self.canPresent = canPresent
        self.phase = phase
        self.terminalPhase = terminalPhase
        self.recheckAfterPresentation = recheckAfterPresentation
    }

    deinit {
        disposable.dispose()
        dismissPrompt?()
    }

    func cancel() {
        cancelled = true
        phase = terminalPhase
        dispose()
    }

    func isCurrent(_ expected: Phase) -> Bool {
        guard phase == expected else { return false }
        guard canPresent(), window != nil else {
            cancel()
            requestDidFinish()
            return false
        }
        return !recheckAfterPresentation || (!cancelled && phase == expected)
    }

    func end() -> Bool {
        guard phase != terminalPhase else { return false }
        phase = terminalPhase
        dispose()
        return true
    }

    func finish(_ respond: (Window) -> Void) {
        guard end() else { return }
        defer { requestDidFinish() }
        guard !cancelled, canPresent(), let window else { return }
        respond(window)
    }

    func requestDidFinish() {}

    func startStep<T, E>(_ phase: Phase, signal: () -> Signal<T, E>, next: ((T) -> Void)? = nil, error: ((E) -> Void)? = nil, empty: (() -> Void)? = nil, completed: (() -> Void)? = nil) {
        self.phase = phase
        let pending = MetaDisposable()
        disposable.set(pending)
        guard isCurrent(phase) else { return }
        let stream = signal()
        guard isCurrent(phase) else { return }
        var received = false
        pending.set(stream.start(next: { [weak self] value in
            received = true
            guard let self, self.isCurrent(phase) else { return }
            next?(value)
        }, error: { [weak self] err in
            guard let self, self.isCurrent(phase) else { return }
            error?(err)
        }, completed: { [weak self] in
            guard let self, self.isCurrent(phase) else { return }
            if !received { empty?() }
            completed?()
        }))
    }

    private func dispose() {
        disposable.dispose()
        let dismiss = dismissPrompt
        dismissPrompt = nil
        dismiss?()
    }
}

enum BrowserPageRequestSlot {
    static func begin<Owner: AnyObject, Request: AnyObject>(_ owner: Owner, at keyPath: ReferenceWritableKeyPath<Owner, Request?>,
                                                            canPresent: () -> Bool, create: (@escaping (Request) -> Void) -> Request) -> Request? {
        guard owner[keyPath: keyPath] == nil, canPresent() else { return nil }
        let request = create { [weak owner] request in
            if owner?[keyPath: keyPath] === request { owner?[keyPath: keyPath] = nil }
        }
        owner[keyPath: keyPath] = request
        return request
    }

    static func remove<Request>(_ current: inout Request?) -> Request? {
        let request = current
        current = nil
        return request
    }
}
