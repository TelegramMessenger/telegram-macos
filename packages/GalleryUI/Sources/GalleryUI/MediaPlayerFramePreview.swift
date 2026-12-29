import LottiePlayer
import Foundation
import LoomCore
import SwiftSignalKit
import TelegramCore
import MediaDecodeXPC

typealias MediaPlayerFramePreviewResult = FramePreviewUpdate<LoomPixelImage>
typealias MediaPlayerFramePreview = FramePreviews<IsolatedMediaPreviewStream>

final class IsolatedMediaPreviewStream: FramePreviewStream {
    private let stream: MediaDecodeStream

    init(_ stream: MediaDecodeStream) {
        self.stream = stream
    }

    func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void) {
        stream.seek(toSeconds: seconds, preferredTimescale: preferredTimescale, completion: completion)
    }

    func read(completion: @escaping (Result<MediaDecodeOutput?, FramePreviewFailure>) -> Void) {
        stream.read { completion($0.mapError(FramePreviewFailure.init)) }
    }

    func image(_ frame: MediaDecodeOutput) -> LoomPixelImage? {
        guard case let .video(frame) = frame else { return nil }
        return isolatedMediaImage(frame, info: stream.info, maximumSize: CGSize(width: 1280, height: 1280))
    }

    func close() {
        stream.close()
    }
}

private extension FramePreviewFailure {
    init(_ error: MediaDecodeError) {
        switch error {
        case .busy: self = .busy
        case .poisoned, .rejected, .missingTrack: self = .permanent
        default: self = .temporary
        }
    }
}

private extension FramePreviewDelays {
    static let mediaDecode = FramePreviewDelays(
        reopen: { MediaDecodeBackoff.delay(attempt: $0, initial: 0.5, maximum: 30, jitter: Double.random(in: 0 ... 1)) },
        busy: { MediaDecodeBackoff.delay(attempt: $0, initial: 0.002, maximum: 0.032, jitter: Double.random(in: 0 ... 1)) }
    )
}

extension FramePreviews where Stream == IsolatedMediaPreviewStream {
    convenience init(engine: TelegramEngine, fileReference: FileMediaReference) {
        self.init { queue in
            FramePreviewSource(queue: queue, delays: .mediaDecode) { completion in
                let opened: (Result<MediaDecodeStream, MediaDecodeError>) -> Void = { result in
                    completion(result.map(IsolatedMediaPreviewStream.init).mapError(FramePreviewFailure.init))
                }
                let reference = fileReference.resourceReference(fileReference.media.resource)
                if let size = fileReference.media.size ?? reference.resource.size, size > 0 {
                    let input = IsolatedMediaResourceInput(postbox: engine.account.postbox, reference: reference, size: size, location: fileReference.userLocation, contentType: fileReference.userContentType, fetchAutomatically: true)
                    MediaDecodeClient.shared.open(input: input, size: size, identity: input.identity, audio: false, hardware: false, completion: opened)
                    return ActionDisposable { input.cancel() }
                }
                let fetch = engine.resources.fetch(reference: reference, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, statsCategory: .generic).start()
                let data = (engine.resources.data(resource: EngineMediaResource(reference.resource)) |> filter { $0.isComplete } |> take(1)).start(next: { value in
                    openIsolatedMedia(path: value.storagePath, audio: false, hardware: false, completion: opened)
                })
                return ActionDisposable { data.dispose(); fetch.dispose() }
            }
        }
    }
}
