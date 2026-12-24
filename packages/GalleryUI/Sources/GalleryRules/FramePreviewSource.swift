import Foundation
import SwiftSignalKit

package enum FramePreviewFailure: Error {
    case busy
    case temporary
    case permanent
}

package protocol FramePreviewStream: AnyObject {
    associatedtype Frame
    associatedtype Image

    func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void)
    func read(completion: @escaping (Result<Frame?, FramePreviewFailure>) -> Void)
    func image(_ frame: Frame) -> Image?
    func close()
}

package struct FramePreviewDelays {
    let reopen: (_ attempt: Int) -> Double
    let busy: (_ attempt: Int) -> Double

    package init(reopen: @escaping (_ attempt: Int) -> Double, busy: @escaping (_ attempt: Int) -> Double) {
        self.reopen = reopen
        self.busy = busy
    }
}

package enum FramePreviewResult<Image> {
    case waitingForData
    case image(Image?)
}

package final class FramePreviewSource<Stream: FramePreviewStream> {
    package typealias Open = (@escaping (Result<Stream, FramePreviewFailure>) -> Void) -> Disposable

    private final class Request {
        let timestamp: Double
        let complete: (Stream.Image?) -> Void
        var cancelled = false

        init(timestamp: Double, complete: @escaping (Stream.Image?) -> Void) {
            self.timestamp = timestamp
            self.complete = complete
        }
    }

    private let queue: Queue
    private let delays: FramePreviewDelays
    private let open: Open
    private let readyValue = ValuePromise(false, ignoreRepeated: true)
    private let openDisposable = MetaDisposable()
    private var stream: Stream?
    private var active: Request?
    private var pending: Request?
    private var opening = false
    private var openGeneration = 0
    private var terminal = false
    private var reopenAt = 0.0
    private var reopenAttempt = 0
    private var busyAttempt = 0
    package var ready: Signal<Bool, NoError> { readyValue.get() }

    package init(queue: Queue, delays: FramePreviewDelays, open: @escaping Open) {
        self.queue = queue
        self.delays = delays
        self.open = open
        startOpen()
    }

    private func startOpen() {
        guard stream == nil, !opening, !terminal else { return }
        opening = true
        openGeneration += 1
        let generation = openGeneration
        let queue = self.queue
        openDisposable.set(open { [weak self] result in
            queue.async { [weak self] in
                guard let self, self.openGeneration == generation, self.opening else {
                    if case let .success(stream) = result { stream.close() }
                    return
                }
                self.opening = false
                switch result {
                case let .success(stream):
                    self.stream = stream
                    self.reopenAttempt = 0
                case let .failure(error):
                    self.streamFailed(error)
                }
                self.readyValue.set(true)
                self.pump()
            }
        })
    }

    private func streamFailed(_ error: FramePreviewFailure) {
        if error == .permanent {
            terminal = true
        } else {
            reopenAt = Date.timeIntervalSinceReferenceDate + delays.reopen(reopenAttempt)
            reopenAttempt += 1
        }
    }

    private func dropStream(_ error: FramePreviewFailure) {
        stream?.close()
        stream = nil
        openDisposable.set(nil)
        streamFailed(error)
    }

    deinit {
        openDisposable.dispose()
        stream?.close()
    }

    package func takeFrame(at timestamp: Double) -> Signal<FramePreviewResult<Stream.Image>, NoError> {
        Signal { [weak self] subscriber in
            guard let self, timestamp.isFinite else {
                subscriber.putNext(.image(nil)); subscriber.putCompletion()
                return EmptyDisposable
            }
            let request = Request(timestamp: max(0, timestamp), complete: { image in
                subscriber.putNext(.image(image)); subscriber.putCompletion()
            })
            subscriber.putNext(.waitingForData)
            self.queue.async { [weak self] in
                guard let self else { return }
                self.pending?.complete(nil)
                self.pending = request
                self.pump()
            }
            return ActionDisposable { [weak self] in
                self?.queue.async { request.cancelled = true }
            }
        }
    }

    private func pump() {
        guard active == nil, let request = pending else { return }
        pending = nil
        guard !request.cancelled else { pump(); return }
        if stream == nil, !opening, !terminal, Date.timeIntervalSinceReferenceDate >= reopenAt {
            startOpen()
        }
        guard let stream else {
            if opening {
                pending = request
                return
            }
            request.complete(nil)
            pump()
            return
        }
        active = request
        stream.seek(toSeconds: request.timestamp, preferredTimescale: 1_000_000) { [weak self] accepted in
            self?.queue.async { [weak self] in
                guard let self else { return }
                if !accepted || request.cancelled { self.finish(request, image: nil) }
                else { self.read(request) }
            }
        }
    }

    private func read(_ request: Request) {
        guard active === request, !request.cancelled, let stream else { finish(request, image: nil); return }
        stream.read { [weak self] result in
            self?.queue.async { [weak self] in
                guard let self, self.active === request else { return }
                guard !request.cancelled else { self.finish(request, image: nil); return }
                if case .failure(.busy) = result {
                    let delay = self.delays.busy(self.busyAttempt)
                    self.busyAttempt += 1
                    self.queue.after(delay) { [weak self] in self?.read(request) }
                    return
                }
                self.busyAttempt = 0
                switch result {
                case let .success(frame?):
                    self.finish(request, image: stream.image(frame))
                case let .failure(error):
                    if self.stream === stream { self.dropStream(error) }
                    self.finish(request, image: nil)
                case .success:
                    self.finish(request, image: nil)
                }
            }
        }
    }

    private func finish(_ request: Request, image: Stream.Image?) {
        guard active === request else { return }
        active = nil
        if !request.cancelled { request.complete(image) }
        pump()
    }
}
