public final class DocumentRecognitionCache<Requests> {
    public typealias Progress = (Double) -> Void

    private let make: () -> Requests
    private let setProgress: (Requests, Progress?) -> Void
    private var cached: Requests?

    public init(make: @escaping () -> Requests, setProgress: @escaping (Requests, Progress?) -> Void) {
        self.make = make
        self.setProgress = setProgress
    }

    public func withRequests<T>(progress: Progress?, body: (Requests) throws -> T) rethrows -> T {
        let requests = cached ?? make()
        cached = nil
        if let progress { setProgress(requests, progress) }
        defer { setProgress(requests, nil) }
        let result = try body(requests)
        cached = requests
        return result
    }

    public func reset() { cached = nil }
}
