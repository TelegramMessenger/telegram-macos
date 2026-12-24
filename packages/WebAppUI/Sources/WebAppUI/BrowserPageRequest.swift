import PlatformServices
import SwiftSignalKit

class BrowserPageRequest<Phase: Equatable>: BrowserRequestState<Phase, PlatformWindow> {
    private let disposable: MetaDisposable

    init(window: PlatformWindow, canPresent: @escaping () -> Bool,
         phase: Phase, terminalPhase: Phase, recheckAfterPresentation: Bool = true) {
        let subscription = MetaDisposable()
        self.disposable = subscription
        super.init(window: window, canPresent: canPresent, phase: phase, terminalPhase: terminalPhase,
                   recheckAfterPresentation: recheckAfterPresentation, dispose: subscription.dispose)
    }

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
}
