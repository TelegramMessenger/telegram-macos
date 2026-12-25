import ChatUI
import DataUsageUI
import MediaRecorder
import SwiftSignalKit

func installMediaRecorderUIHooks() {
    MediaRecorderHooks.installChat(recordingNotStored: { context, sentDuration in
        guard let context = context as? AccountContext else { return }
        Queue.mainQueue().async { showVoiceNotStoredWarning(sentDuration: sentDuration, context: context) }
    }, videoNotStored: { context, duration, isSent in
        guard let context = context as? AccountContext else { return }
        Queue.mainQueue().async { showVideoNotStoredWarning(duration: duration, isSent: isSent, context: context) }
    })
}
