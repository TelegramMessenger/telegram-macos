import Foundation
import PlatformServices

final class StoryCameraVideoRecorder {
    var onStarted: (() -> Void)?
    var onFinished: ((StoryDraftFile?, Double) -> Void)?
    private let recorder: PlatformCameraVideoRecorder?

    convenience init(queue: DispatchQueue) {
        self.init(queue: queue, recorder: Platform.current.cameraVideoRecorder(queue: queue))
    }

    init(queue: DispatchQueue, recorder: PlatformCameraVideoRecorder?) {
        self.recorder = recorder
        self.recorder?.onStarted = { [weak self] in self?.onStarted?() }
        self.recorder?.onFinished = { [weak self] url, duration in
            let file = url.map { StoryDraftFile($0, owned: true) }
            self?.onFinished?(file, duration)
        }
    }

    var hasVideoConnection: Bool { recorder?.hasVideoConnection == true }

    func isReady(recordsVideoNote: Bool) -> Bool { recorder?.hasVideoConnection ?? !recordsVideoNote }

    func install(in session: AnyObject, allowsAudio: Bool) {
        recorder?.install(in: session, allowsAudio: allowsAudio)
    }

    func record(maximumDuration: Double) {
        guard let recorder else { onFinished?(nil, 0); return }
        recorder.record(maximumDuration: maximumDuration)
    }

    func stop() { recorder?.stop() }
    func cancel() { recorder?.cancel() }
}
