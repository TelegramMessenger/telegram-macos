import SwiftSignalKit

final class PeerMediaPaginationDriver<State, Page, Output> {
    private var state: State
    private let initialOutput: ((State) -> Output)?
    private let currentOutput: (State) -> Output
    private let request: (State) -> Signal<Page, NoError>
    private let apply: (inout State, Page) -> Bool
    private let publish: (Output) -> Void
    private let requestDisposable = MetaDisposable()
    private let loadMoreDisposable = MetaDisposable()
    private let disposed = Atomic(value: false)
    private var loading = false
    private var completed = false

    init(
        initialState: State,
        initialOutput: ((State) -> Output)? = nil,
        currentOutput: @escaping (State) -> Output,
        request: @escaping (State) -> Signal<Page, NoError>,
        apply: @escaping (inout State, Page) -> Bool,
        publish: @escaping (Output) -> Void
    ) {
        self.state = initialState
        self.initialOutput = initialOutput
        self.currentOutput = currentOutput
        self.request = request
        self.apply = apply
        self.publish = publish
    }

    func start(loadMore: Signal<Void, NoError>) {
        loadMoreDisposable.set((loadMore |> deliverOnMainQueue).start(next: { [weak self] in
            self?.loadNext()
        }))
        if let initialOutput {
            publish(initialOutput(state))
        }
        loadNext()
    }

    private func loadNext() {
        guard !disposed.with({ $0 }), !loading, !completed else {
            return
        }
        loading = true
        let currentRequest = MetaDisposable()
        requestDisposable.set(currentRequest)
        var receivedResult = false
        currentRequest.set((request(state) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self, !self.disposed.with({ $0 }) else {
                return
            }
            receivedResult = true
            self.completed = self.apply(&self.state, page)
            self.loading = false
            self.publish(self.currentOutput(self.state))
        }, completed: { [weak self] in
            guard let self, !receivedResult, !self.disposed.with({ $0 }) else {
                return
            }
            self.loading = false
            self.publish(self.currentOutput(self.state))
        }))
    }

    func dispose() {
        _ = disposed.swap(true)
        requestDisposable.dispose()
        loadMoreDisposable.dispose()
    }

    deinit {
        dispose()
    }
}

func peerMediaPaginate<State, Page, Output>(
    loadMore: Signal<Void, NoError>,
    initialState: State,
    initialOutput: ((State) -> Output)? = nil,
    currentOutput: @escaping (State) -> Output,
    request: @escaping (State) -> Signal<Page, NoError>,
    apply: @escaping (inout State, Page) -> Bool
) -> Signal<Output, NoError> {
    return Signal { subscriber in
        let driver = PeerMediaPaginationDriver(
            initialState: initialState,
            initialOutput: initialOutput,
            currentOutput: currentOutput,
            request: request,
            apply: apply,
            publish: { subscriber.putNext($0) }
        )
        driver.start(loadMore: loadMore)
        return ActionDisposable {
            driver.dispose()
        }
    } |> runOn(.mainQueue())
}
