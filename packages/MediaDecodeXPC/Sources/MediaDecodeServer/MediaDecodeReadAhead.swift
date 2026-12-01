final class MediaDecodeReadAhead<Frame> {
    private let read: () -> (Int32, Frame)
    private let release: (Frame) -> Void
    private var pending: (Int32, Frame)?

    init(read: @escaping () -> (Int32, Frame), release: @escaping (Frame) -> Void) {
        self.read = read
        self.release = release
    }

    deinit { reset() }

    func prefetch() {
        guard pending == nil else { return }
        let next = read()
        if next.0 == -2 { release(next.1) }
        else { pending = next }
    }

    func take() -> (Int32, Frame) {
        guard let pending else { return read() }
        self.pending = nil
        return pending
    }

    func reset() {
        if let pending { release(pending.1) }
        pending = nil
    }
}
