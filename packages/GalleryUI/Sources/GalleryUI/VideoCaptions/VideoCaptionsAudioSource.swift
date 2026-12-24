import Foundation
import SwiftSignalKit
import TelegramCore
import HLSPlayback
import TelegramMedia
import MediaDecodeXPC

private final class CaptionRangeInput: MediaDecodeInputSource {
    let size: Int64
    let bytes: (Range<Int64>) -> Data?
    private let queue = DispatchQueue(label: "org.telegram.gallery.captionInput")

    init(size: Int64, bytes: @escaping (Range<Int64>) -> Data?) {
        self.size = size
        self.bytes = bytes
    }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        guard offset >= 0, offset < size, count > 0, count <= 8388608 else {
            reply(nil)
            return
        }
        queue.async {
            reply(self.bytes(offset ..< offset + min(Int64(count), self.size - offset)))
        }
    }
}

extension MediaDecodeStream: VideoCaptionAudioStream {
    package func readAudio(completion: @escaping (VideoCaptionAudioFrame?) -> Void) {
        read { result in
            guard case let .success(.audio(frame)?) = result else { completion(nil); return }
            completion(VideoCaptionAudioFrame(data: frame.data, channels: frame.channels, sampleCount: frame.sampleCount,
                                              sampleRate: frame.sampleRate, seconds: frame.presentationTimeSeconds))
        }
    }
}

private extension VideoCaptionAudioFile {
    init(engine: TelegramEngine, file: FileMediaReference, userLocation: MediaResourceUserLocation) {
        let resource = EngineMediaResource(file.media.resource)
        self.init(
            size: file.media.size,
            isLocal: engine.resources.status(resource: resource) |> map { $0 == .Local },
            data: { range in
                engine.resources.rangeData(resource: resource, size: file.media.size ?? 0, range: range) |> map { data, _ in data }
            },
            fetch: { range in
                engine.resources.fetch(
                    reference: file.resourceReference(file.media.resource),
                    userLocation: userLocation,
                    userContentType: .video,
                    range: (range, .default),
                    statsCategory: .video,
                    preferBackgroundReferenceRevalidation: true,
                    continueInBackground: false
                )
                |> map { _ -> Void in
                    return Void()
                }
                |> `catch` { _ -> Signal<Void, NoError> in
                    return .complete()
                }
            })
    }
}

extension VideoCaptionsReader {
    convenience init(engine: TelegramEngine, file: FileMediaReference, hls: (playlist: FileMediaReference, file: FileMediaReference)?) {
        let userLocation = file.userLocation
        self.init(file: VideoCaptionAudioFile(engine: engine, file: file, userLocation: userLocation), hls: hls.map { hls in
            HLS(file: VideoCaptionAudioFile(engine: engine, file: hls.file, userLocation: userLocation),
                playlistSize: hls.playlist.media.size, playlist: Signal { subscriber in
                    let quality = HLSNativeQualityFile(level: 0, file: hls.file, playlistFile: hls.playlist, size: hls.file.media.size ?? 0)
                    let loader = HLSNativePlaylistLoader(mediaBox: engine.account.postbox.mediaBox, userLocation: userLocation, files: [quality], startLevel: 0)
                    loader.onPlaylist = { _, playlist in subscriber.putNext(playlist) }
                    loader.onPlaylistRejected = { _ in subscriber.putNext(nil) }
                    loader.start()
                    return ActionDisposable { loader.cancel() }
                })
        }, open: { size, read, completion in
            let identity = "captions-" + file.media.resource.id.stringRepresentation + "-\(size)"
            MediaDecodeClient.shared.open(input: CaptionRangeInput(size: size, bytes: read), size: size, identity: identity, audio: true, hardware: false) { result in
                completion(try? result.get())
            }
        })
    }
}
