import ChatCore
import MediaRecorder
import SwiftSignalKit
import TelegramContext

public extension MediaRecorderHooks {
    static func installChat(recordingNotStored: @escaping (any AccountContextProtocol, Double?) -> Void = { _, _ in },
                            videoNotStored: @escaping (any AccountContextProtocol, Double?, Bool) -> Void = { _, _, _ in }) {
        setPendingRecording = { interaction, data, analytics, request in
            guard let interaction = interaction as? ChatInteraction else { request?.end(); return }
            let keeps = interaction.storesDraft && interaction.mode != .scheduled
            let data = keeps ? interaction.presentation.recordingState?.keptUntilSent(data, in: interaction.chatLocation, context: interaction.context) ?? data : data
            interaction.submitRecording(data, analyticsContext: analytics, request: request)
        }
        clearRecordingState = { ($0 as? ChatInteraction)?.update { $0.withoutRecordingState() } }
        (self.recordingNotStored, self.videoNotStored) = (recordingNotStored, videoNotStored)
    }
}
