import MediaRecorder
import MediaRecorderUI
import TGUIKit

func installVideoRecorderPresentationHooks() {
    VideoRecorderPresentationHooks.shared = VideoRecorderPresentationHooks(
        makeModal: { context, state, sendMedia, sendRecordedMedia, resetState in
            VideoRecorderModalController(context: context, state: state, sendMedia: sendMedia, sendRecordedMedia: sendRecordedMedia, resetState: resetState)
        },
        closeModal: {
            closeModal(VideoRecorderModalController.self)
        },
        isMouseInsideModal: {
            findModal(VideoRecorderModalController.self)?.view._mouseInside() ?? false
        }
    )
}
