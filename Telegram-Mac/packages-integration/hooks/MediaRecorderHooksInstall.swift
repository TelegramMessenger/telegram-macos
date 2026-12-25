import ChatUI
import DataUsageUI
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
    }, recordingNotStored: { context, sentDuration in
        guard let context = context as? AccountContext else { return }
        Queue.mainQueue().async { showVoiceNotStoredWarning(sentDuration: sentDuration, context: context) }
    }))
}
