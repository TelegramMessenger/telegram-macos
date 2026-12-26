import ChatUI
import DataUsageUI
import MediaRecorder
import SwiftSignalKit

public extension AppHooks {
    static func installMediaRecorder() {
        MediaRecorderHooks.installChat(recordingNotStored: { context, sentDuration in
            Queue.mainQueue().async { showVoiceNotStoredWarning(sentDuration: sentDuration, context: context) }
        }, videoNotStored: { context, duration, isSent in
            Queue.mainQueue().async { showVideoNotStoredWarning(duration: duration, isSent: isSent, context: context) }
        })
    }
}
