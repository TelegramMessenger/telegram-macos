import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func loomContactLinks() -> Signal<Value, NoError> {
        Signal { subscriber in
            let task = MetaDisposable()
            var attempt = 0
            var hasValue = false
            func request() {
                let current = MetaDisposable()
                task.set(current)
                current.set((self.peers.exportContactToken() |> deliverOnMainQueue).start(next: { token in
                    let now = Int(self.account.network.getApproximateRemoteTimestamp())
                    let expires = Int(token?.expires ?? 0)
                    if let token, expires > now || !hasValue {
                        subscriber.putNext(["url": .string(token.url), "expires": .int(expires)])
                        hasValue = true
                    }
                    let interval = LoomContactLink.delay(expires: expires, now: now, attempt: attempt)
                    attempt = expires > now ? 0 : min(4, attempt + 1)
                    let next = Signal<Void, NoError>.single(()) |> delay(interval, queue: .mainQueue())
                    task.set(next.start(next: request))
                }))
            }
            request()
            return task
        }
    }
}
