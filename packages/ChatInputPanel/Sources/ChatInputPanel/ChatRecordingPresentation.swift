import ChatCore
import MediaRecorder

extension ChatRecordingState: @retroactive ChatRecordingHandle {}

public extension ChatPresentationInterfaceState {
    var recordingState: ChatRecordingState? { recording as? ChatRecordingState }
}
