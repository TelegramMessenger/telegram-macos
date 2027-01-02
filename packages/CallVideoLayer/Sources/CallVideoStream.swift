import CallParts
import Foundation
import InputDataUI
import LoomApp
import LoomUI
import SwiftSignalKit

public protocol VideoSource: AnyObject {
    typealias Output = VideoSourceOutput
    var currentOutput: Output? { get }
    func addOnUpdated(_ f: @escaping () -> Void) -> Disposable
}

private final class AdaptedCallVideoSource: VideoSource {
    private let queue = Queue(name: "AdaptedCallVideoSource")
    private let maker = CallVideoOutputMaker()
    private var listeners = Bag<() -> Void>()
    private(set) var currentOutput: Output?
    private let listenerCount = Atomic<Int>(value: 0)
    private let waiting = Atomic<CallPicture?>(value: nil)
    private var frames: Disposable?

    init(videoStreamSignal: Signal<CallPicture, NoError>) {
        frames = (CallVideoTuning.isOptimized ? videoStreamSignal : videoStreamSignal |> deliverOnMainQueue).start(next: { [weak self] in self?.receive($0) })
    }

    deinit { frames?.dispose() }

    private func receive(_ picture: CallPicture) {
        if CallVideoTuning.isOptimized && listenerCount.with({ $0 }) == 0 { return }
        guard waiting.swap(picture) == nil else { return }
        queue.async { [weak self] in self?.convert() }
    }

    private func convert() {
        guard let picture = waiting.swap(nil), !CallVideoTuning.isOptimized || listenerCount.with({ $0 }) > 0, let next = maker.output(of: picture) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !CallVideoTuning.isOptimized || !self.listeners.isEmpty else { return }
            self.currentOutput = next
            for listener in self.listeners.copyItems() { listener() }
        }
    }

    func addOnUpdated(_ f: @escaping () -> Void) -> Disposable {
        let index = listeners.add(f)
        _ = listenerCount.modify { $0 + 1 }
        return ActionDisposable { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.listeners.remove(index)
                let count = self.listenerCount.modify { max(0, $0 - 1) }
                if count == 0 && CallVideoTuning.isOptimized { self.releaseOutputs() }
            }
        }
    }

    private func releaseOutputs() {
        currentOutput = nil
        queue.async { [maker] in maker.clear() }
    }
}

public func MetalVideoMakeSource(videoStreamSignal: Signal<CallPicture, NoError>) -> VideoSource {
    AdaptedCallVideoSource(videoStreamSignal: videoStreamSignal)
}

private let callVideoDocument: Document = {
    guard let document = try? LoomScreenSource.bundled(id: "call.video", bundle: .module).bundledDocument() else { preconditionFailure("Missing call video document") }
    return document
}()

public func MetalVideoMakeView(_ video: LoomHostedLayer) -> LoomApplicationPage {
    let page = LoomApplicationPage(id: "call.video", document: callVideoDocument, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: CGRect(x: 0, y: 0, width: 300, height: 300), layers: { _ in video }, trust: .app)
    let view = page.platformView!
    (view.passesThroughNonInteractive, view.onFrameSizeChange) = (true, { [weak view] _, _ in view?.updateNow() })
    view.updateNow()
    return page
}

public func MetalVideoMakeVideo(videoSource: VideoSource) -> MetalCallVideo {
    let video = MetalCallVideo()
    video.video = videoSource
    return video
}
