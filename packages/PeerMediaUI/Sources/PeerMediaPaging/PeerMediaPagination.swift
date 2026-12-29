import SwiftSignalKit

func peerMediaPaginate<State, Page, Output>(
    loadMore: Signal<Void, NoError>,
    initialState: State,
    initialOutput: ((State) -> Output)? = nil,
    currentOutput: @escaping (State) -> Output,
    request: @escaping (State) -> Signal<Page, NoError>,
    apply: @escaping (inout State, Page) -> Bool
) -> Signal<Output, NoError> {
    return Signal { subscriber in
        var state = initialState
        var loading = false
        var completed = false
        let disposed = Atomic(value: false)
        let active = MetaDisposable()

        func loadNext() {
            guard !disposed.with({ $0 }), !loading, !completed else { return }
            loading = true
            let current = MetaDisposable()
            active.set(current)
            var received = false
            current.set((request(state) |> take(1) |> deliverOnMainQueue).start(next: { page in
                guard !disposed.with({ $0 }) else { return }
                received = true
                completed = apply(&state, page)
                loading = false
                subscriber.putNext(currentOutput(state))
            }, completed: {
                guard !received, !disposed.with({ $0 }) else { return }
                loading = false
                subscriber.putNext(currentOutput(state))
            }))
        }

        let more = (loadMore |> deliverOnMainQueue).start(next: { _ in loadNext() })
        if let initialOutput { subscriber.putNext(initialOutput(state)) }
        loadNext()
        return ActionDisposable {
            _ = disposed.swap(true)
            active.dispose()
            more.dispose()
        }
    } |> runOn(.mainQueue())
}
