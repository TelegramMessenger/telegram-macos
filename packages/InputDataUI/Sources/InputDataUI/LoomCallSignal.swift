import LoomApp
import LoomUI
import PlatformServices
import SwiftSignalKit

extension LoomCall {
    public var hostWindow: PlatformWindow? { (origin as? PlatformHost)?.hostWindow }

    public func secretField(_ name: String) -> LoomSecretField? { (origin as? any LoomSecretFieldHost)?.secretField(name) }

    public func secret(_ name: String) -> String? { secretField(name).flatMap { $0.isAttached ? $0.text : nil } }

    public var ownerScreen: LoomScreenController? {
        (origin as? PlatformHost).flatMap { LoomScreenController.owner(of: $0) }
    }

    public func complete<T, E>(_ signal: Signal<T, E>, value: @escaping (T) -> Value = { _ in .null }, error: @escaping (E) -> Value = { _ in .string("failed") }) {
        waiveTimeout()
        let disposable = (signal |> deliverOnMainQueue).start(next: { reply(value($0)) }, error: { fail(error($0)) }, completed: { reply(.null) })
        onCancel { disposable.dispose() }
    }
}
