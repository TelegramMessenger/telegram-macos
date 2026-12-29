import Dispatch
import SwiftSignalKit
import TelegramCore

final class PeerChannelMembersOnlineContexts {
    private final class Subscription: Disposable {
        private weak var owner: PeerChannelMembersOnlineContexts?
        private let peerId: EnginePeer.Id
        private(set) var isDisposed = false

        init(owner: PeerChannelMembersOnlineContexts, peerId: EnginePeer.Id) {
            self.owner = owner
            self.peerId = peerId
        }

        func dispose() {
            Queue.mainQueue().async { [self] in
                guard !isDisposed else { return }
                isDisposed = true
                owner?.remove(self, peerId: peerId)
            }
        }
    }

    private final class Context {
        var subscribers: [(token: Subscription, updated: (Int32) -> Void)] = []
        var disposable: Disposable?
        var value: Int32?
        var emptyTimer: SwiftSignalKit.Timer?
        private var revision = 0

        func deliver(_ value: Int32, revision currentRevision: Int) {
            guard currentRevision > revision else { return }
            revision = currentRevision
            self.value = value
            let readers = subscribers
            for index in readers.indices {
                guard revision == currentRevision else { break }
                if !readers[index].token.isDisposed {
                    readers[index].updated(value)
                }
            }
        }

        deinit {
            disposable?.dispose()
        }
    }

    private var contexts: [EnginePeer.Id: Context] = [:]

    func subscribe(peerId: EnginePeer.Id, request: @autoclosure () -> Signal<Int32, NoError>, updated: @escaping (Int32) -> Void) -> Disposable {
        let context: Context
        if let current = contexts[peerId] {
            context = current
            context.emptyTimer?.invalidate()
            context.emptyTimer = nil
        } else {
            context = Context()
            contexts[peerId] = context
            let signal = request()
                |> then(.complete() |> delay(30.0, queue: .mainQueue()))
                |> restart
            context.disposable = signal.start(next: { [weak context] value in
                let revision = nextMemberUpdateRevision()
                if Queue.mainQueue().isCurrent() {
                    context?.deliver(value, revision: revision)
                } else {
                    DispatchQueue.main.async {
                        context?.deliver(value, revision: revision)
                    }
                }
            })
        }

        let subscription = Subscription(owner: self, peerId: peerId)
        context.subscribers.append((subscription, updated))
        updated(context.value ?? 0)
        return subscription
    }

    private func remove(_ subscription: Subscription, peerId: EnginePeer.Id) {
        guard let context = contexts[peerId],
              let index = context.subscribers.firstIndex(where: { $0.token === subscription }) else { return }
        context.subscribers.remove(at: index)
        guard context.subscribers.isEmpty else { return }
        let timer = SwiftSignalKit.Timer(timeout: 60.0, repeat: false, completion: { [weak self, weak context] in
            guard let self, let context, self.contexts[peerId] === context, context.subscribers.isEmpty else { return }
            self.contexts.removeValue(forKey: peerId)
        }, queue: .mainQueue())
        context.emptyTimer = timer
        timer.start()
    }
}
