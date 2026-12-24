import ChatUI
import FoundationUtils
import MediaRecorder
import SwiftSignalKit

func installMediaRecorderUIHooks() {
    MediaRecorderHooks.install(MediaRecorderHooks(setPendingRecording: { chatInteraction, data, analyticsContext, request in
        guard let chatInteraction = chatInteraction as? ChatInteraction else {
            request?.end()
            return
        }
        chatInteraction.recordingSubmissionPromise.set(data |> map { ($0, analyticsContext, request) })
    }, clearRecordingState: { chatInteraction in
        (chatInteraction as? ChatInteraction)?.update { $0.withoutRecordingState() }
    }, recordingNotStored: { context in
        guard let context = context as? AccountContext, let space = freeSystemGigabytes(), space < 5 else { return }
        Queue.mainQueue().async { context.presentOutOfMemoryWarning(freeSpace: space) }
    }))
}
