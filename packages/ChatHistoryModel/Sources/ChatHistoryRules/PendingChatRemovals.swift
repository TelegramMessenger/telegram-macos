import Foundation
import PlatformServices
import TelegramCore
import SwiftSignalKit
import TelegramContext

public struct PendingChatRemovalToast: Equatable {
    public let peerId: EnginePeer.Id
    public let text: String
    public let deadline: TimeInterval
    public let duration: Double
}

public final class PendingChatRemovals {
    private typealias Pending = (peerId: EnginePeer.Id, clear: (() -> Signal<Void, NoError>)?, commit: () -> Signal<Never, NoError>)

    public static let timeout: Double = 5.0
    private static var instances: [AccountRecordId: PendingChatRemovals] = [:]

    public static func get(_ context: any AccountContextProtocol) -> PendingChatRemovals {
        let removals = instances[context.account.id] ?? PendingChatRemovals()
        instances[context.account.id] = removals
        return removals
    }

    public static func commitAll() { instances.values.forEach { $0.commitPending() } }

    private var pending: Pending?
    private var timer: SwiftSignalKit.Timer?
    private var hidden: Set<EnginePeer.Id> = [] { didSet { hiddenValue.set(hidden) } }
    private let hiddenValue = ValuePromise<Set<EnginePeer.Id>>([], ignoreRepeated: true)
    private let toastValue = ValuePromise<PendingChatRemovalToast?>(nil, ignoreRepeated: true)

    public let committed = ValuePipe<EnginePeer.Id>()
    public var hiddenPeerIds: Signal<Set<EnginePeer.Id>, NoError> { hiddenValue.get() }
    public var toast: Signal<PendingChatRemovalToast?, NoError> { toastValue.get() }

    public func schedule(peerId: EnginePeer.Id, text: String, clear: (() -> Signal<Void, NoError>)? = nil, commit: @escaping () -> Signal<Never, NoError>) {
        guard !hidden.contains(peerId) else { return }
        commitPending()
        pending = (peerId, clear, commit)
        hidden.insert(peerId)
        toastValue.set(PendingChatRemovalToast(peerId: peerId, text: text, deadline: PlatformClock.now + Self.timeout, duration: Self.timeout))
        timer = SwiftSignalKit.Timer(timeout: Self.timeout, repeat: false, completion: { [weak self] in self?.commitPending() }, queue: .mainQueue())
        timer?.start()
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

    public func clearBeforeSending(to peerId: EnginePeer.Id) {
        guard pending?.peerId == peerId, let clear = pending?.clear else { return }
        undo()
        _ = clear().start()
    }

    private func commitPending() {
        guard let (peerId, _, commit) = takePending() else { return }
        committed.putNext(peerId)
        _ = (commit() |> deliverOnMainQueue).start(completed: { [weak self] in self?.hidden.remove(peerId) })
    }
}
