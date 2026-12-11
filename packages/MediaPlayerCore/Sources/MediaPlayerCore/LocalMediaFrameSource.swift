import Foundation
import CoreMedia
import SwiftSignalKit
import TelegramMediaPlayer

final class LocalMediaFrameSource: DecodedMediaFrameSource {
    private let queue: Queue
    private let source: MediaFrameSource

    init(queue: Queue, source: MediaFrameSource) {
        self.queue = queue
        self.source = source
    }

    func addEventSink(_ f: @escaping (DecodedMediaTrackEvent) -> Void) -> Int {
        source.addEventSink { event in
            if case .endOfStream = event {
                f(.decodedEndOfStream(.audio))
                f(.decodedEndOfStream(.video))
            }
        }
    }

    func removeEventSink(_ index: Int) { source.removeEventSink(index) }

    func generateFrames(until timestamp: Double, types: [MediaTrackFrameType]) {
        source.generateFrames(until: timestamp, types: types)
    }

    func seek(timestamp: Double) -> Signal<QueueLocalObject<DecodedMediaFrameSourceSeekResult>, MediaFrameSourceSeekError> {
        let queue = self.queue
        return source.seek(timestamp: timestamp) |> map { result in
            QueueLocalObject(queue: queue, generate: {
                var converted: DecodedMediaFrameSourceSeekResult!
                result.with { value in
                    converted = DecodedMediaFrameSourceSeekResult(buffers: DecodedMediaPlaybackBuffers(audioBuffer: value.buffers.audioBuffer, videoBuffer: value.buffers.videoBuffer), extraDecodedVideoFrames: value.extraDecodedVideoFrames, timestamp: value.timestamp)
                }
                return converted
            })
        }
    }
}
