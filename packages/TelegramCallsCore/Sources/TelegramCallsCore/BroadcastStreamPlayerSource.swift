import BroadcastPlayback
import Foundation
import MediaPlayerCore
import TelegramCore

final class BroadcastStreamPlayerSource {
    private struct Part {
        let timestampMs: Int64
        let file: EngineTempBoxFile
        let offset: Double
        let codecName: String?
    }

    private let show: ([MediaPart]) -> Void
    private var parts: [Part] = []
    private var timeline = BroadcastStreamTimeline()

    var partTimestampsMs: [Int64] { self.parts.map(\.timestampMs) }

    init(show: @escaping ([MediaPart]) -> Void) {
        self.show = show
    }

    func add(segmentTimestampMs: Int64, sliceFile: EngineTempBoxFile, audioDurationSeconds: Double?, codecName: String? = nil) {
        let offset = self.timeline.offset(timestampMs: segmentTimestampMs, audioDurationSeconds: audioDurationSeconds)
        self.parts.removeAll(where: { part in
            if part.timestampMs == segmentTimestampMs {
                BroadcastStreamPlayerSource.dispose(part.file)
                return true
            }
            return false
        })
        self.parts.append(Part(timestampMs: segmentTimestampMs, file: sliceFile, offset: offset, codecName: codecName))
        self.parts.sort(by: { $0.timestampMs < $1.timestampMs })
        self.publish()
    }

    func remove(timestampsMs: [Int64]) {
        let removed = Set(timestampsMs)
        self.removeParts(where: { removed.contains($0.timestampMs) })
    }

    func removePlayed(before positionMs: Int64) {
        self.removeParts(where: { $0.timestampMs + BroadcastLivePosition.partDurationMs < positionMs - 1000 })
    }

    deinit {
        for part in self.parts {
            EngineTempBox.shared.dispose(part.file)
        }
    }

    func removeAll() {
        self.removeParts(where: { _ in true })
    }

    private func removeParts(where predicate: (Part) -> Bool) {
        var removedAny = false
        self.parts.removeAll(where: { part in
            if predicate(part) {
                BroadcastStreamPlayerSource.dispose(part.file)
                removedAny = true
                return true
            }
            return false
        })
        if removedAny {
            self.publish()
        }
    }

    private static func dispose(_ file: EngineTempBoxFile) {
        DispatchQueue.main.async {
            EngineTempBox.shared.dispose(file)
        }
    }

    private func publish() {
        self.show(self.parts.map { part in
            MediaPart(
                startTime: Double(part.timestampMs) / 1000.0,
                endTime: Double(part.timestampMs + BroadcastLivePosition.partDurationMs) / 1000.0,
                file: part.file,
                codecName: part.codecName,
                offsetTime: part.offset
            )
        })
    }
}
