import Foundation
import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext

public struct PendingChatRemovalToast: Equatable {
    public let peerId: PeerId
    public let text: String
    public let deadline: TimeInterval
    public let duration: Double
}

public final class PendingChatRemovals {
    private struct Pending {
        let peerId: PeerId
        let commit: () -> Signal<Never, NoError>
    }

    public static let timeout: Double = 5.0
    private static var instances: [AccountRecordId: PendingChatRemovals] = [:]

    public static func get(_ context: any AccountContextProtocol) -> PendingChatRemovals {
        if let current = instances[context.account.id] { return current }
        let value = PendingChatRemovals()
        instances[context.account.id] = value
        return value
    }

    private var pending: Pending?
    private var timer: SwiftSignalKit.Timer?
    private var hidden: Set<PeerId> = [] { didSet { hiddenValue.set(hidden) } }
    private let hiddenValue = ValuePromise<Set<PeerId>>([], ignoreRepeated: true)
    private let toastValue = ValuePromise<PendingChatRemovalToast?>(nil, ignoreRepeated: true)

    public var hiddenPeerIds: Signal<Set<PeerId>, NoError> { hiddenValue.get() }
    public var toast: Signal<PendingChatRemovalToast?, NoError> { toastValue.get() }

    public func schedule(peerId: PeerId, text: String, commit: @escaping () -> Signal<Never, NoError>) {
        guard !hidden.contains(peerId) else { return }
        commitPending()
        pending = Pending(peerId: peerId, commit: commit)
        hidden.insert(peerId)
        toastValue.set(PendingChatRemovalToast(peerId: peerId, text: text, deadline: PlatformClock.now + Self.timeout, duration: Self.timeout))
        let timer = SwiftSignalKit.Timer(timeout: Self.timeout, repeat: false, completion: { [weak self] in self?.commitPending() }, queue: .mainQueue())
        self.timer = timer
        timer.start()
    }

    private func takePending() -> Pending? {
        timer?.invalidate()
        timer = nil
        guard let pending = self.pending else { return nil }
        self.pending = nil
        toastValue.set(nil)
        return pending
    }

    public func undo() {
        if let pending = takePending() { hidden.remove(pending.peerId) }
    }

    private func commitPending() {
        guard let pending = takePending() else { return }
        let peerId = pending.peerId
        _ = (pending.commit() |> deliverOnMainQueue).start(completed: { [weak self] in self?.hidden.remove(peerId) })
    }
}
