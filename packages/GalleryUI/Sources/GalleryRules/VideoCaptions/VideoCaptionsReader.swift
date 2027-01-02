import Foundation
import SwiftSignalKit

package struct VideoCaptionAudioFrame {
    let data: Data
    let channels: Int
    let sampleCount: Int
    let sampleRate: Int
    let seconds: Double

    package init(data: Data, channels: Int, sampleCount: Int, sampleRate: Int, seconds: Double) {
        self.data = data
        self.channels = channels
        self.sampleCount = sampleCount
        self.sampleRate = sampleRate
        self.seconds = seconds
    }
}

package protocol VideoCaptionAudioStream: AnyObject {
    func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void)
    func readAudio(completion: @escaping (VideoCaptionAudioFrame?) -> Void)
    func close()
}

package struct VideoCaptionAudioFile {
    let size: Int64?
    let isLocal: Signal<Bool, NoError>
    let data: (Range<Int64>) -> Signal<Data, NoError>
    let fetch: (Range<Int64>) -> Signal<Void, NoError>

    package init(size: Int64?, isLocal: Signal<Bool, NoError>, data: @escaping (Range<Int64>) -> Signal<Data, NoError>, fetch: @escaping (Range<Int64>) -> Signal<Void, NoError>) {
        self.size = size
        self.isLocal = isLocal
        self.data = data
        self.fetch = fetch
    }
}

package final class VideoCaptionsReader {
    package typealias Read = (Range<Int64>) -> Data?
    package typealias Open = (_ size: Int64, _ read: @escaping Read, _ completion: @escaping (VideoCaptionAudioStream?) -> Void) -> Void

    package typealias Playlist = (header: Range<Int64>, segments: [(start: Double, end: Double, bytes: Range<Int64>)])

    package struct HLS {
        let file: VideoCaptionAudioFile
        let playlistSize: Int64?
        let playlist: Signal<Playlist?, NoError>

        package init(file: VideoCaptionAudioFile, playlistSize: Int64?, playlist: Signal<Playlist?, NoError>) {
            self.file = file
            self.playlistSize = playlistSize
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

    private let file: VideoCaptionAudioFile
    private let hls: HLS?
    private let open: Open
    private let queue = DispatchQueue(label: "org.telegram.videoCaptions.audio", qos: .userInitiated)

    private var playlist: Playlist?

    package init(file: VideoCaptionAudioFile, hls: HLS?, open: @escaping Open) {
        self.file = file
        self.hls = hls
        self.open = open
    }

    package func samples(range: Range<Double>) -> Signal<[Float]?, NoError> {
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
        guard let window = VideoCaptionAudioWindow(range) else { return nil }
        if let hls = self.hls, !self.isLocal(cancellation: cancellation) {
            return self.read(hls: hls, window: window, cancellation: cancellation)
        }
        guard let size = self.file.size else {
            return nil
        }
        return decodeAudio(size: size, read: { bytes in
            return self.bytes(self.file, size: size, range: bytes, cancellation: cancellation)
        }, window: window, isCancelled: {
            return cancellation.isCancelled
        })
    }

    private func isLocal(cancellation: Cancellation) -> Bool {
        let result = Box<Bool>()
        let semaphore = DispatchSemaphore(value: 0)
        cancellation.set(semaphore)
        let disposable = (self.file.isLocal
        |> take(1)).start(next: { isLocal in
            result.value = isLocal
            semaphore.signal()
        })
        semaphore.wait()
        disposable.dispose()
        cancellation.set(nil)
        return result.value ?? false
    }

    private func read(hls: HLS, window: VideoCaptionAudioWindow, cancellation: Cancellation) -> [Float]? {
        guard let size = hls.file.size, let playlist = self.playlist(hls: hls, cancellation: cancellation) else {
            return nil
        }
        var result: [Float]?
        for segment in playlist.segments {
            guard let part = window.segment(start: segment.start, end: segment.end) else { continue }
            if cancellation.isCancelled {
                return nil
            }

            guard let header = self.bytes(hls.file, size: size, range: playlist.header, cancellation: cancellation), let body = self.bytes(hls.file, size: size, range: segment.bytes, cancellation: cancellation) else {
                return nil
            }
            let data = header + body

            guard let samples = decodeAudio(size: Int64(data.count), read: { bytes in
                return data.subdata(in: (data.startIndex + Int(bytes.lowerBound)) ..< (data.startIndex + Int(bytes.upperBound)))
            }, window: part, isCancelled: {
                return cancellation.isCancelled
            }) else {
                continue
            }
            var combined = result ?? [Float](repeating: 0.0, count: window.sampleRange.count)
            result = nil
            for (index, sample) in zip(part.sampleRange, samples) {
                combined[index] += sample
            }
            result = combined
        }
        return result
    }

    private func playlist(hls: HLS, cancellation: Cancellation) -> Playlist? {
        if let playlist = self.playlist {
            return playlist
        }
        guard let size = hls.file.size, size > 0,
              let playlistSize = hls.playlistSize, (1...2097152).contains(playlistSize) else { return nil }
        let result = Box<Playlist>()
        let semaphore = DispatchSemaphore(value: 0)
        let loading = MetaDisposable()
        cancellation.set(semaphore)
        DispatchQueue.main.async {
            guard !cancellation.isCancelled else { return }
            loading.set(hls.playlist.start(next: { playlist in
                result.value = playlist
                semaphore.signal()
            }))
        }
        _ = semaphore.wait(timeout: .now() + 30)
        cancellation.set(nil)
        DispatchQueue.main.async { loading.dispose() }
        self.playlist = result.value
        return self.playlist
    }

    private func bytes(_ file: VideoCaptionAudioFile, size: Int64, range: Range<Int64>, cancellation: Cancellation) -> Data? {
        if range.isEmpty || range.lowerBound < 0 || range.upperBound > size || range.upperBound - range.lowerBound > 67108864 || cancellation.isCancelled {
            return nil
        }
        let result = Box<Data>()
        let semaphore = DispatchSemaphore(value: 0)
        cancellation.set(semaphore)
        let dataDisposable = file.data(range).start(next: { data in
            if Int64(data.count) == range.upperBound - range.lowerBound {
                result.value = data
                semaphore.signal()
            }
        })
        let fetchDisposable = MetaDisposable()
        if semaphore.wait(timeout: .now() + 0.05) == .timedOut {
            fetchDisposable.set((file.fetch(range)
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

private extension VideoCaptionsReader {
    func decodeAudio(size: Int64, read: @escaping (Range<Int64>) -> Data?, window: VideoCaptionAudioWindow, isCancelled: () -> Bool) -> [Float]? {
        guard size > 0 else { return nil }
        let opened = Box<VideoCaptionAudioStream>()
        let ready = DispatchSemaphore(value: 0)
        open(size, read) { stream in
            opened.value = stream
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
        if let seconds = window.seekSeconds {
            let sought = DispatchSemaphore(value: 0)
            stream.seek(toSeconds: seconds, preferredTimescale: VideoCaptionAudioWindow.timescale) { _ in sought.signal() }
            guard wait(sought) else { return nil }
        }
        var samples = [Float](repeating: 0, count: window.sampleRange.count)
        var mixer = VideoCaptionPCM(window: window)
        var found = false
        for _ in 0 ..< 32768 {
            let box = Box<VideoCaptionAudioFrame>()
            let pending = DispatchSemaphore(value: 0)
            stream.readAudio { frame in
                box.value = frame
                pending.signal()
            }
            guard wait(pending) else { return nil }
            guard let frame = box.value else { break }
            let pts = frame.seconds
            guard pts.isFinite else { return nil }
            if pts >= window.range.upperBound { break }
            if mixer.mix(frame.data, channels: frame.channels, sampleCount: frame.sampleCount, sampleRate: frame.sampleRate, pts: pts,
                         start: window.origin, into: &samples) {
                found = true
            }
        }
        return found ? samples : nil
    }
}
