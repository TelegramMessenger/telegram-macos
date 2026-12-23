import LottiePlayer
import Foundation
import LoomCore
import SwiftSignalKit
import Postbox
import TelegramCore
import MediaDecodeXPC

protocol IsolatedMediaPreviewStream: AnyObject {
    var info: MediaDecodeInfo { get }
    func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void)
    func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void)
    func close()
}

extension MediaDecodeStream: IsolatedMediaPreviewStream {}

enum IsolatedMediaFramePreviewResult {
    case waitingForData
    case image(LoomPixelImage?)
}

final class IsolatedMediaFramePreviewSource {
    private final class Request {
        let timestamp: Double
        let complete: (LoomPixelImage?) -> Void
        var cancelled = false

        init(timestamp: Double, complete: @escaping (LoomPixelImage?) -> Void) {
            self.timestamp = timestamp
            self.complete = complete
        }
    }

    static let maximumSide: CGFloat = 1280

    private let queue: Queue
    private let open: (@escaping (Result<IsolatedMediaPreviewStream, MediaDecodeError>) -> Void) -> Disposable
    private let readyValue = ValuePromise(false, ignoreRepeated: true)
    private let openDisposable = MetaDisposable()
    private var stream: IsolatedMediaPreviewStream?
    private var active: Request?
    private var pending: Request?
    private var opening = false
    private var openGeneration = 0
    private var terminal = false
    private var reopenAt = 0.0
    private var reopenBackoff = MediaDecodeBackoff(initial: 0.5, maximum: 30)
    private var readBusy = MediaDecodeBackoff(initial: 0.002, maximum: 0.032)
    var ready: Signal<Bool, NoError> { readyValue.get() }

    init(queue: Queue, open: @escaping (@escaping (Result<IsolatedMediaPreviewStream, MediaDecodeError>) -> Void) -> Disposable) {
        self.queue = queue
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
                    self.reopenBackoff.reset()
                case let .failure(error):
                    self.streamFailed(error)
                }
                self.readyValue.set(true)
                self.pump()
            }
        })
    }

    private func streamFailed(_ error: MediaDecodeError) {
        switch error {
        case .poisoned, .rejected, .missingTrack:
            terminal = true
        default:
            reopenAt = Date.timeIntervalSinceReferenceDate + reopenBackoff.next()
        }
    }

    private func dropStream(_ error: MediaDecodeError) {
        stream?.close()
        stream = nil
        openDisposable.set(nil)
        streamFailed(error)
    }

    convenience init(queue: Queue, postbox: Postbox, fileReference: FileMediaReference) {
        self.init(queue: queue, open: { completion in
            let reference = fileReference.resourceReference(fileReference.media.resource)
            if let size = fileReference.media.size ?? reference.resource.size, size > 0 {
                let input = IsolatedMediaResourceInput(postbox: postbox, reference: reference, size: size, location: fileReference.userLocation, contentType: fileReference.userContentType, fetchAutomatically: true)
                MediaDecodeClient.shared.open(input: input, size: size, identity: input.identity, audio: false, hardware: false) { result in
                    completion(result.map { $0 as IsolatedMediaPreviewStream })
                }
                return ActionDisposable { input.cancel() }
            }
            let fetch = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: reference, statsCategory: .generic).start()
            let data = (postbox.mediaBox.resourceData(reference.resource) |> filter { $0.complete } |> take(1)).start(next: { value in
                openIsolatedMedia(path: value.storagePath, audio: false, hardware: false) { result in
                    completion(result.map { $0 as IsolatedMediaPreviewStream })
                }
            })
            return ActionDisposable { data.dispose(); fetch.dispose() }
        })
    }

    deinit {
        openDisposable.dispose()
        stream?.close()
    }

    func takeFrame(at timestamp: Double) -> Signal<IsolatedMediaFramePreviewResult, NoError> {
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
                    self.queue.after(self.readBusy.next()) { [weak self] in self?.read(request) }
                    return
                }
                self.readBusy.reset()
                switch result {
                case let .success(.video(frame)):
                    self.finish(request, image: isolatedMediaImage(frame, info: stream.info, maximumSize: CGSize(width: IsolatedMediaFramePreviewSource.maximumSide, height: IsolatedMediaFramePreviewSource.maximumSide)))
                case let .failure(error):
                    if self.stream === stream { self.dropStream(error) }
                    self.finish(request, image: nil)
                case .success:
                    self.finish(request, image: nil)
                }
            }
        }
    }

    private func finish(_ request: Request, image: LoomPixelImage?) {
        guard active === request else { return }
        active = nil
        if !request.cancelled { request.complete(image) }
        pump()
    }
}
