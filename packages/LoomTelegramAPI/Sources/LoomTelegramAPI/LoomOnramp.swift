public final class LoomOnramp {
    public let address: String
    private let navigate: (String) -> (() -> Void)?
    private var pending: (() -> Void)?
    private var cancel: (() -> Void)?

    public init(address: String, navigate: @escaping (String) -> (() -> Void)?) {
        self.address = address
        self.navigate = navigate
    }

    deinit { cancel?() }

    public func start(_ request: () -> () -> Void) {
        cancel?()
        pending = nil
        cancel = request()
    }

    public func prepare(_ url: String) -> Bool {
        pending = navigate(url)
        return pending != nil
    }

    public func open() {
        let action = pending
        pending = nil
        action?()
    }

    public func stop() {
        cancel?()
        cancel = nil
    }
}
