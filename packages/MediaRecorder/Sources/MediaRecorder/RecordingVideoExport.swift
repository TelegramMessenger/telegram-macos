import Foundation
import SwiftSignalKit

final class RecordingVideoExportResult {
    let path: String
    let duration: Double
    private let owned = Atomic(value: true)

    init(path: String, duration: Double) {
        self.path = path
        self.duration = duration
    }

    func takePath() -> String? {
        guard owned.swap(false) else { return nil }
        return path
    }

    func discard() {
        guard owned.swap(false) else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    deinit {
        discard()
    }
}

private final class RecordingVideoExportStorage {
    let path = NSTemporaryDirectory() + "recording_\(UUID().uuidString).mp4"
    private let transferred = Atomic(value: false)

    func transfer(duration: Double) -> RecordingVideoExportResult {
        _ = transferred.swap(true)
        return RecordingVideoExportResult(path: path, duration: duration)
    }

    func removeUnclaimed() {
        guard !transferred.with({ $0 }) else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    deinit {
        removeUnclaimed()
    }
}

private final class RecordingVideoExportOperation {
    static let queue = Queue(name: "org.telegram.recording-video-export")
    private let cancelled = Atomic(value: false)
    private let storage = RecordingVideoExportStorage()
    private let subscriber: Subscriber<RecordingVideoExportResult?, NoError>
    private var exporter: (any VideoRecorderExporter)?
    private var finished = false

    init(subscriber: Subscriber<RecordingVideoExportResult?, NoError>) {
        self.subscriber = subscriber
    }

    func start(asset: any VideoRecorderAsset, trimRange: Range<Double>?) {
        guard !finished else { return }
        guard !cancelled.with({ $0 }), let duration = recordingVideoDuration(asset),
            let exporter = MediaRecorderHooks.shared.makeVideoExporter?(asset) else {
            finish(succeeded: false)
            return
        }
        if let trimRange {
            guard trimRange.lowerBound.isFinite, trimRange.upperBound.isFinite,
                trimRange.lowerBound >= 0, trimRange.lowerBound < trimRange.upperBound,
                trimRange.upperBound <= duration else {
                finish(succeeded: false)
                return
            }
        }
        self.exporter = exporter
        let storage = self.storage
        exporter.start(outputPath: storage.path, trimRange: trimRange) { [weak self, storage] succeeded in
            Self.queue.justDispatch {
                guard let self else {
                    storage.removeUnclaimed()
                    return
                }
                self.finish(succeeded: succeeded)
            }
        }
    }

    private func finish(succeeded: Bool) {
        guard !finished else {
            storage.removeUnclaimed()
            return
        }
        finished = true
        let duration = succeeded && !cancelled.with({ $0 }) ? recordingVideoDuration(MediaRecorderHooks.shared.makeVideoAsset?(URL(fileURLWithPath: storage.path))) : nil
        if let duration, !cancelled.with({ $0 }) {
            let result = storage.transfer(duration: duration)
            exporter = nil
            subscriber.putNext(result)
            subscriber.putCompletion()
        } else {
            exporter?.cancel()
            exporter = nil
            storage.removeUnclaimed()
            if !cancelled.with({ $0 }) {
                subscriber.putNext(nil)
                subscriber.putCompletion()
            }
        }
    }

    func cancel() {
        _ = cancelled.swap(true)
        Self.queue.async {
            self.finish(succeeded: false)
        }
    }

    deinit {
        exporter?.cancel()
        storage.removeUnclaimed()
    }
}

func passthroughExport(asset: any VideoRecorderAsset) -> Signal<RecordingVideoExportResult?, NoError> {
    return Signal { subscriber in
        let operation = RecordingVideoExportOperation(subscriber: subscriber)
        RecordingVideoExportOperation.queue.justDispatch {
            operation.start(asset: asset, trimRange: nil)
        }
        return ActionDisposable {
            operation.cancel()
        }
    }
}

func exportTrimmedVideo(path: String, range: Range<Double>) -> Signal<RecordingVideoExportResult?, NoError> {
    return Signal { subscriber in
        let operation = RecordingVideoExportOperation(subscriber: subscriber)
        RecordingVideoExportOperation.queue.justDispatch {
            guard let asset = MediaRecorderHooks.shared.makeVideoAsset?(URL(fileURLWithPath: path)) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return
            }
            operation.start(asset: asset, trimRange: range)
        }
        return ActionDisposable {
            operation.cancel()
        }
    }
}
