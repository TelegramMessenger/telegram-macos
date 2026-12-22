import Foundation
import SwiftSignalKit
import TelegramCore
import HLSPlayback
import MediaDecodeXPC
import CoreMedia

final class VideoCaptionsAudioSource {
    struct HLS {
        let file: FileMediaReference
        let playlist: FileMediaReference

        init(file: FileMediaReference, playlist: FileMediaReference) {
            self.file = file
            self.playlist = playlist
        }
    }

    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private var semaphore: DispatchSemaphore?

        var isCancelled: Bool {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.cancelled
        }

        func set(_ semaphore: DispatchSemaphore?) {
            self.lock.lock()
            self.semaphore = semaphore
            let cancelled = self.cancelled
            self.lock.unlock()
            if cancelled {
                semaphore?.signal()
            }
        }

        func cancel() {
            self.lock.lock()
            self.cancelled = true
            let semaphore = self.semaphore
            self.lock.unlock()
            semaphore?.signal()
        }
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var storedValue: T?

        var value: T? {
            get {
                self.lock.lock()
                defer { self.lock.unlock() }
                return self.storedValue
            } set(value) {
                self.lock.lock()
                self.storedValue = value
                self.lock.unlock()
            }
        }
    }

    private let engine: TelegramEngine
    private let userLocation: MediaResourceUserLocation
    private let file: FileMediaReference
    private let hls: HLS?
    private let queue = DispatchQueue(label: "org.telegram.videoCaptions.audio", qos: .userInitiated)

    private var playlist: HLSMediaPlaylist?

    init(engine: TelegramEngine, userLocation: MediaResourceUserLocation, file: FileMediaReference, hls: HLS?) {
        self.engine = engine
        self.userLocation = userLocation
        self.file = file
        self.hls = hls
    }

    func samples(range: Range<Double>) -> Signal<[Float]?, NoError> {
        return Signal { subscriber in
            let cancellation = Cancellation()
            self.queue.async {
                if cancellation.isCancelled {
                    return
                }
                let samples = self.read(range: range, cancellation: cancellation)
                if cancellation.isCancelled {
                    return
                }
                subscriber.putNext(samples)
                subscriber.putCompletion()
            }
            return ActionDisposable {
                cancellation.cancel()
            }
        }
    }

    private func read(range: Range<Double>, cancellation: Cancellation) -> [Float]? {
        if let hls = self.hls, !self.isLocal(cancellation: cancellation) {
            return self.read(hls: hls, range: range, cancellation: cancellation)
        }
        guard let size = self.file.media.size else {
            return nil
        }
        return decodeAudio(size: size, read: { bytes in
            return self.bytes(self.file, size: size, range: bytes, cancellation: cancellation)
        }, range: range, isCancelled: {
            return cancellation.isCancelled
        })
    }

    private func isLocal(cancellation: Cancellation) -> Bool {
        let result = Box<Bool>()
        let semaphore = DispatchSemaphore(value: 0)
        cancellation.set(semaphore)
        let disposable = (self.engine.resources.status(resource: EngineMediaResource(self.file.media.resource))
        |> take(1)).start(next: { status in
            result.value = status == .Local
            semaphore.signal()
        })
        semaphore.wait()
        disposable.dispose()
        cancellation.set(nil)
        return result.value ?? false
    }

    private func read(hls: HLS, range: Range<Double>, cancellation: Cancellation) -> [Float]? {
        guard let size = hls.file.media.size, let playlist = self.playlist(hls: hls, cancellation: cancellation) else {
            return nil
        }
        var result: [Float]?
        let count = Int(((range.upperBound - range.lowerBound) * 16000.0).rounded())
        for segment in playlist.segments where segment.end > range.lowerBound && segment.start < range.upperBound {
            if cancellation.isCancelled {
                return nil
            }

            guard let header = self.bytes(hls.file, size: size, range: playlist.initSegment, cancellation: cancellation), let body = self.bytes(hls.file, size: size, range: segment.byteRange, cancellation: cancellation) else {
                return nil
            }
            let data = header + body

            let segmentRange = max(range.lowerBound, segment.start - 1.0) ..< min(range.upperBound, segment.end + 1.0)
            guard !segmentRange.isEmpty, let samples = decodeAudio(size: Int64(data.count), read: { bytes in
                return data.subdata(in: (data.startIndex + Int(bytes.lowerBound)) ..< (data.startIndex + Int(bytes.upperBound)))
            }, range: segmentRange, isCancelled: {
                return cancellation.isCancelled
            }) else {
                continue
            }
            var combined = result ?? [Float](repeating: 0.0, count: count)
            result = nil
            let offset = Int(((segmentRange.lowerBound - range.lowerBound) * 16000.0).rounded())
            for index in 0 ..< samples.count where offset + index < count {
                combined[offset + index] += samples[index]
            }
            result = combined
        }
        return result
    }

    private func playlist(hls: HLS, cancellation: Cancellation) -> HLSMediaPlaylist? {
        if let playlist = self.playlist {
            return playlist
        }
        guard let size = hls.file.media.size, size > 0,
              let playlistSize = hls.playlist.media.size, (1...2097152).contains(playlistSize) else { return nil }
        let result = Box<HLSMediaPlaylist>()
        let semaphore = DispatchSemaphore(value: 0)
        let quality = HLSNativeQualityFile(level: 0, file: hls.file, playlistFile: hls.playlist, size: size)
        let loader = HLSNativePlaylistLoader(engine: engine, userLocation: userLocation, files: [quality], startLevel: 0)
        cancellation.set(semaphore)
        DispatchQueue.main.async {
            guard !cancellation.isCancelled else { return }
            loader.onPlaylist = { _, playlist in
                result.value = playlist
                semaphore.signal()
            }
            loader.onPlaylistRejected = { _ in semaphore.signal() }
            loader.start()
        }
        _ = semaphore.wait(timeout: .now() + 30)
        cancellation.set(nil)
        DispatchQueue.main.async { loader.cancel() }
        self.playlist = result.value
        return self.playlist
    }

    private func bytes(_ file: FileMediaReference, size: Int64, range: Range<Int64>, cancellation: Cancellation) -> Data? {
        if range.isEmpty || range.lowerBound < 0 || range.upperBound > size || range.upperBound - range.lowerBound > 67108864 || cancellation.isCancelled {
            return nil
        }
        let result = Box<Data>()
        let semaphore = DispatchSemaphore(value: 0)
        cancellation.set(semaphore)
        let dataDisposable = self.engine.resources.rangeData(resource: EngineMediaResource(file.media.resource), size: size, range: range).start(next: { data, _ in
            if Int64(data.count) == range.upperBound - range.lowerBound {
                result.value = data
                semaphore.signal()
            }
        })
        let fetchDisposable = MetaDisposable()
        if semaphore.wait(timeout: .now() + 0.05) == .timedOut {
            let fetch = self.engine.resources.fetch(
                reference: file.resourceReference(file.media.resource),
                userLocation: self.userLocation,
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
            fetchDisposable.set((fetch
            |> then(.complete()
            |> delay(2.0, queue: Queue.concurrentDefaultQueue()))
            |> restart).start())
            _ = semaphore.wait(timeout: .now() + 30)
        }
        dataDisposable.dispose()
        fetchDisposable.dispose()
        cancellation.set(nil)
        return cancellation.isCancelled ? nil : result.value
    }
}

private final class CaptionRangeInput: NSObject, MediaDecodeInputXPC {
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

private extension VideoCaptionsAudioSource {
    func decodeAudio(size: Int64, read: @escaping (Range<Int64>) -> Data?, range: Range<Double>, isCancelled: () -> Bool) -> [Float]? {
        guard size > 0, !range.isEmpty, range.upperBound - range.lowerBound <= 91 else { return nil }
        let input = CaptionRangeInput(size: size, bytes: read)
        let opened = Box<MediaDecodeStream>()
        let ready = DispatchSemaphore(value: 0)
        MediaDecodeClient.shared.open(input: input, size: size, identity: "captions-" + file.media.resource.id.stringRepresentation + "-\(size)", audio: true, hardware: false) { result in
            opened.value = try? result.get()
            ready.signal()
        }
        func wait(_ semaphore: DispatchSemaphore) -> Bool {
            while !isCancelled() {
                if semaphore.wait(timeout: .now() + 0.1) == .success { return true }
            }
            return false
        }
        guard wait(ready), let stream = opened.value else { return nil }
        defer { stream.close() }
        if range.lowerBound > 0.2 {
            let sought = DispatchSemaphore(value: 0)
            stream.seek(to: CMTime(seconds: range.lowerBound - 0.2, preferredTimescale: 16000)) { _ in sought.signal() }
            guard wait(sought) else { return nil }
        }
        var samples = [Float](repeating: 0, count: Int(((range.upperBound - range.lowerBound) * 16000).rounded()))
        var mixer = VideoCaptionPCM()
        var found = false
        for _ in 0 ..< 32768 {
            let box = Box<MediaDecodeAudioFrame>()
            let pending = DispatchSemaphore(value: 0)
            stream.read { result in
                if case let .success(.audio(frame)?) = result { box.value = frame }
                pending.signal()
            }
            guard wait(pending) else { return nil }
            guard let frame = box.value else { break }
            let pts = frame.pts.seconds
            guard pts.isFinite, frame.format == .int16 else { return nil }
            if pts >= range.upperBound { break }
            if mixer.mix(frame.data, channels: frame.channels, sampleCount: frame.sampleCount, sampleRate: frame.sampleRate, pts: pts, start: range.lowerBound, into: &samples) {
                found = true
            }
        }
        return found ? samples : nil
    }
}
