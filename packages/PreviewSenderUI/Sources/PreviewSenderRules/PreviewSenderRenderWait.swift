public struct PreviewSenderRenderWait {
    public private(set) var isRendering = false
    public private(set) var cancel: (() -> Void)?
    private var send: (() -> Void)?
    public var holdsSend: Bool { send != nil }

    public init() {}

    public mutating func start() { (isRendering, cancel) = (true, nil) }

    public mutating func hold(_ send: @escaping () -> Void) { self.send = send }

    public mutating func offerCancel(_ cancel: @escaping () -> Void) -> Bool {
        if isRendering { self.cancel = cancel }
        return isRendering
    }

    public mutating func finish() -> Bool {
        defer { (isRendering, cancel) = (false, nil) }
        return isRendering
    }

    public mutating func dropSend() -> Bool {
        defer { send = nil }
        return send != nil
    }

    public mutating func takeSend(when isReady: () -> Bool) -> (() -> Void)? {
        guard !isRendering, let send, isReady() else { return nil }
        self.send = nil
        return send
    }
}
