import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

public final class PasskeyList: LoomBoundLibrary, LoomPageBackend {
    let items: [TelegramPasskey]
    public init?(_ arguments: LoomScreenArguments) { items = arguments.native("passkeys") ?? [] }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation.handler == .passkeys else { return nil }
        func row(_ key: TelegramPasskey) -> Value { LoomAppData.passkeyRow(id: key.id, name: key.name, date: key.date, emojiId: key.emojiId) }
        if read.operation == .passkeys { emit(LoomAppDataUpdate(.list(items.map(row)))); return {} }
        guard case let .createPasskey(attempt) = read.fields, attempt > 0 else { return {} }
        var settled = false
        func finish(_ status: String, _ key: TelegramPasskey? = nil) {
            guard !settled else { return }
            settled = true
            emit(LoomAppDataUpdate(LoomAppData.passkeyResult(attempt: attempt, status: status, passkey: key.map(row) ?? .null)))
        }
        let engine = backend.engine
        let registration = engine.auth.requestPasskeyRegistration() |> take(1) |> deliverOnMainQueue
            |> mapToSignal { options -> Signal<LoomPasskeyAuthorization, NoError> in
                guard let options, let window = call.ownerScreen?.window else { return .single(.failed) }
                return PasskeyAuthorization.authorize(options, in: window)
            }
            |> deliverOnMainQueue |> mapToSignal { result -> Signal<TelegramPasskey?, NoError> in
                switch result {
                case let .authorized(id, clientData, attestation):
                    return engine.auth.requestCreatePasskey(id: id, clientData: clientData, attestationObject: attestation) |> take(1)
                case .cancelled: finish("cancelled"); return .complete()
                case .failed: return .complete()
                }
            }
        let disposable = (registration |> deliverOnMainQueue).start(next: { finish($0 == nil ? "failed" : "created", $0) }, completed: { finish("failed") })
        return { settled = true; disposable.dispose() }
    }
    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { guard case let .deletePasskey(id) = write.fields else { return false }; backend.complete(call, backend.engine.auth.deletePasskey(id: id) |> take(1), value: Value.bool); return true }
}
