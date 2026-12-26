import ChatCore
import MediaRecorder
import Postbox
import SwiftSignalKit
import TelegramContext

public extension MediaRecorderHooks {
    static func installChat(recordingNotStored: @escaping (any AccountContextProtocol, Double?) -> Void = { _, _ in },
                            videoNotStored: @escaping (any AccountContextProtocol, Double?, Bool) -> Void = { _, _, _ in }) {
        setPendingRecording = { interaction, data, analytics, request in
            guard let interaction = interaction as? ChatInteraction else { request?.end(); return }
            interaction.recordingSubmissionPromise.set(data |> map { ($0, analytics, request) })
        }
        clearRecordingState = { ($0 as? ChatInteraction)?.update { $0.withoutRecordingState() } }
        (self.recordingNotStored, self.videoNotStored) = (recordingNotStored, videoNotStored)
    }
}
