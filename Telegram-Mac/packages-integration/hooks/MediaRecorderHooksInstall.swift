import ChatUI
import DataUsageUI
import MediaRecorder
import SwiftSignalKit

func installMediaRecorderUIHooks() {
    MediaRecorderHooks.installChat { context, sentDuration in
        guard let context = context as? AccountContext else { return }
        Queue.mainQueue().async { showVoiceNotStoredWarning(sentDuration: sentDuration, context: context) }
    }
}
