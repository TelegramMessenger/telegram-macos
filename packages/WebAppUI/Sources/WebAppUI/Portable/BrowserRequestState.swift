class BrowserRequestState<Phase: Equatable, Presenter> {
    private weak var presenter: AnyObject?
    var window: Presenter? { presenter as? Presenter }
    let canPresent: () -> Bool
    private var disposeSubscription: (() -> Void)?
    var dismissPrompt: (() -> Void)?
    var phase: Phase
    private(set) var cancelled = false
    private let terminalPhase: Phase
    private let recheckAfterPresentation: Bool

    init(window: Presenter, canPresent: @escaping () -> Bool,
         phase: Phase, terminalPhase: Phase, recheckAfterPresentation: Bool = true,
         dispose: (() -> Void)? = nil) {
        self.disposeSubscription = dispose
        presenter = window as AnyObject
        self.canPresent = canPresent
        self.phase = phase
        self.terminalPhase = terminalPhase
        self.recheckAfterPresentation = recheckAfterPresentation
    }

    deinit {
        dispose()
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

    func finish(_ respond: (Presenter) -> Void) {
        guard end() else { return }
        defer { requestDidFinish() }
        guard !cancelled, canPresent(), let window else { return }
        respond(window)
    }

    func requestDidFinish() {}

    private func dispose() {
        let subscription = disposeSubscription
        disposeSubscription = nil
        subscription?()
        let dismiss = dismissPrompt
        dismissPrompt = nil
        dismiss?()
    }
}

enum BrowserPageRequestSlot {
    static func begin<Owner: AnyObject, Request: AnyObject>(_ owner: Owner, at keyPath: ReferenceWritableKeyPath<Owner, Request?>,
                                                            canPresent: () -> Bool, create: (@escaping (AnyObject) -> Void) -> Request) -> Request? {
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
