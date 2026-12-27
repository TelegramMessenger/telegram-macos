import AppAnalytics; import ChatCore; import FeatureNavigation
import MediaRecorder

extension ChatRecordingState: @retroactive ChatRecordingHandle {}

public extension ChatPresentationInterfaceState {
    var recordingState: ChatRecordingState? { recording as? ChatRecordingState }
}

public extension ChatInteraction {
    func sendRecording(_ recorder: ChatRecordingState, via: AnalyticsRecordingJourney.Spec.SubmitVia) {
        guard mode == .scheduled else { return recorder.send(from: self, via: via) }
        recorder.pause()
        recorder.analyticsRecordingJourney?.step(.openSchedule)
        presentDateSelector(context: context, window: context.window, request: .schedule(peerId), analyticsContext: captureAnalyticsContext(), selectedAt: { [weak self] in
            guard let self else { return }
            recordingSchedule = Schedule(date: $0, repeatPeriod: $1)
            recorder.send(from: self, via: via)
        }, cancelled: { recorder.analyticsRecordingJourney?.step(.cancelSchedule) })
    }
}
