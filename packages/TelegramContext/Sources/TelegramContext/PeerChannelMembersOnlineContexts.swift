import SwiftSignalKit
import TelegramCore

final class PeerChannelMembersOnlineContexts {
    private var contexts: [EnginePeer.Id: MemberSubscribers<Int32>] = [:]

    func subscribe(peerId: EnginePeer.Id, request: @autoclosure () -> Signal<Int32, NoError>, updated: @escaping (Int32) -> Void) -> Disposable {
        let context: MemberSubscribers<Int32>
        if let current = contexts[peerId] {
            context = current
        } else {
            context = MemberSubscribers { [weak self] group in
                group.scheduleEmpty(timeout: 60.0) { [weak self, weak group] in
                    guard let self, let group, self.contexts[peerId] === group else { return }
                    self.contexts.removeValue(forKey: peerId)
                }
            }
            contexts[peerId] = context
            let signal = request() |> then(.complete() |> delay(30.0, queue: .mainQueue())) |> restart
            context.disposable = signal.start(next: { [weak context] in context?.receive($0) })
        }
        return context.subscribe(defaultValue: 0, updated: updated)
    }
}
