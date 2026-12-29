import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramCore

extension EnginePeer.Id: @retroactive LoomArgument {
    public init?(loomArgument value: Value) {
        guard let id = Int64(loomArgument: value) else { return nil }
        self = EnginePeer.Id(id)
    }
}

extension EnginePeer.Id: @retroactive LoomValueConvertible {
    public var loomValue: Value { .string(String(toInt64())) }
}

extension TelegramForbiddenInvitePeer: @retroactive LoomValueConvertible {
    public var loomValue: Value { ["id": peer.id.loomValue, "canInviteWithPremium": .bool(canInviteWithPremium), "premiumRequiredToContact": .bool(premiumRequiredToContact)] }
}

extension LoomEmit {
    public func observe<T, E>(_ signal: Signal<T, E>, _ transform: @escaping (T) -> Value) -> () -> Void {
        let disposable = (signal |> deliverOnMainQueue).start(next: { self(transform($0)) })
        return { disposable.dispose() }
    }

    @_disfavoredOverload
    public func observe<T, E, R: LoomValueConvertible>(_ signal: Signal<T, E>, _ transform: @escaping (T) -> R) -> () -> Void {
        observe(signal) { transform($0).loomValue }
    }

    public func follow<T, E>(_ signal: Signal<T, E>, _ next: @escaping (T) -> Void) -> () -> Void {
        let disposable = (signal |> deliverOnMainQueue).start(next: next)
        return { disposable.dispose() }
    }
}
