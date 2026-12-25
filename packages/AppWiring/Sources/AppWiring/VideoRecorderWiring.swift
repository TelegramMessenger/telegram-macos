import InputDataUI
import LoomCore
import MediaRecorder
import TelegramContext

public func videoRecorderPresentationHooks(
    open: @escaping (any AccountContextProtocol, [String: Any], @escaping (Value) -> Void) -> LoomPresentable? = { LoomScreens.open("recorder.video", context: $0, native: $1, onResult: $2) }
) -> VideoRecorderPresentationHooks {
    weak var current: LoomScreenModal?
    return VideoRecorderPresentationHooks(
        present: { context, state, send, sendRecorded, reset in
            var native: [String: Any] = ["recording": state, "send": send]
            native["sendRecorded"] = sendRecorded
            let modal = open(context, native) { if $0.asString != "stopped" { reset() } } as? LoomScreenModal
            if let modal { current = modal }
            return modal
        },
        closeModal: { current?.close() },
        currentModal: { current }
    )
}
