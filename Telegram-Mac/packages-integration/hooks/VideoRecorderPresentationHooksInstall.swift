import MediaRecorder
import LoomAppKit
import InputDataUI

func installVideoRecorderPresentationHooks() {
    weak var current: LoomScreenModal?
    VideoRecorderPresentationHooks.shared = VideoRecorderPresentationHooks(
        present: { context, state, send, sendRecorded, reset in
            var native: [String: Any] = ["recording": state, "send": send]
            native["sendRecorded"] = sendRecorded
            let modal = LoomScreens.open("recorder.video", context: context, native: native) { if $0.asString != "stopped" { reset() } } as? LoomScreenModal
            if let modal { current = modal }
            return modal
        },
        closeModal: { current?.close() },
        currentModal: { current }
    )
}
