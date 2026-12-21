import MediaRecorder
import FeatureScreensUI
import LoomAppKit
import InputDataUI

func installVideoRecorderPresentationHooks() {
    registerVideoRecorderScreen()
    weak var current: LoomScreenModal?
    VideoRecorderPresentationHooks.shared = VideoRecorderPresentationHooks(
        present: { context, state, send, sendRecorded, reset in
            var native: [String: Any] = ["recording": state, "send": send]
            native["sendRecorded"] = sendRecorded
            let modal = LoomScreens.present("recorder.video", context: context, native: native, onResult: { if $0.asString != "stopped" { reset() } })
            if let modal { current = modal }
            return modal
        },
        closeModal: { current?.close() },
        currentModal: { current }
    )
}
