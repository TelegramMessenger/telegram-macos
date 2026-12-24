import Foundation
import LoomCore
import SwiftSignalKit
import TelegramCore

package final class GiftWearAction {
    package enum Outcome {
        case applied
        case failed
        case premiumRequired
        case boostRequired(TelegramChannel, ChannelBoostStatus, MyBoostStatus?)
    }

    private let disposable = MetaDisposable()
    private var pending: (token: UUID, call: LoomCall)?
    package private(set) var isActive = true

    package init() {}

    package func setActive(_ active: Bool) {
        self.isActive = active
        if !active {
            self.reset()
        }
    }

    package func reset() {
        self.disposable.set(nil)
        let call = self.pending?.call
        self.pending = nil
        call?.fail(.string("cancelled"))
    }

    package func perform(_ signal: Signal<Outcome, NoError>, call: LoomCall, completion: @escaping (Outcome) -> Void) {
        guard isActive, pending == nil else { return call.fail("cancelled") }
        let token = UUID()
        pending = (token, call)
        call.waiveTimeout()
        call.onCancel { [weak self] in
            Queue.mainQueue().justDispatch {
                guard let self, self.pending?.token == token else { return }
                self.pending = nil
                self.disposable.set(nil)
            }
        }
        self.disposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] outcome in
            guard let self, self.isActive, self.pending?.token == token else { return }
            self.pending = nil
            completion(outcome)
        }))
    }

    deinit {
        self.disposable.dispose()
    }
}
