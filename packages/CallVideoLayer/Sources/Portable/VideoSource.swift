#if !canImport(Darwin)
import CallParts
import CallVideoCore
import Foundation
import LoomCore
import PlatformServices
import SwiftSignalKit

public final class VideoSourceOutput: CallVideoOutput<PlatformImage, Never> {
    public final class PictureBuffer: DataBuffer {
        public let picture: LoomPixelImage
        public let backdrop: LoomPixelImage

        public init(picture: LoomPixelImage, backdrop: LoomPixelImage) {
            (self.picture, self.backdrop) = (picture, backdrop)
            super.init()
        }
    }
}

private func pixelImage(rgba: [UInt8], width: Int, height: Int) -> LoomPixelImage? {
    var bytes = rgba
    for at in stride(from: 0, to: bytes.count - 3, by: 4) { bytes.swapAt(at, at + 2) }
    return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: bytes)
}

private func output(of picture: CallPicture) -> VideoSourceOutput? {
    guard let source = CallVideoSource(picture), let bitmap = source.frame.bitmap(source.pixels, order: .rgba),
          let image = PlatformImage(width: bitmap.width, height: bitmap.height, pixels: PlatformPixels(premultipliedRGBA: Data(bitmap.bytes))),
          let shown = pixelImage(rgba: bitmap.bytes, width: bitmap.width, height: bitmap.height),
          let backdrop = pixelImage(rgba: CallVideoBackdrop.pixels(of: bitmap), width: CallVideoBackdrop.side, height: CallVideoBackdrop.side) else { return nil }
    return VideoSourceOutput(frame: source.frame, textureLayout: .software(image), dataBuffer: VideoSourceOutput.PictureBuffer(picture: shown, backdrop: backdrop), textureReferences: [])
}

public protocol VideoSource: AnyObject {
    typealias Output = VideoSourceOutput
    var currentOutput: Output? { get }
    func addOnUpdated(_ f: @escaping () -> Void) -> Disposable
}

private final class AdaptedCallVideoSource: VideoSource {
    private let queue = Queue(name: "AdaptedCallVideoSource")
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
        guard let picture = waiting.swap(nil), !CallVideoTuning.isOptimized || listenerCount.with({ $0 }) > 0, let next = output(of: picture) else { return }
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
                if count == 0 && CallVideoTuning.isOptimized { self.currentOutput = nil }
            }
        }
    }
}

public func MetalVideoMakeSource(videoStreamSignal: Signal<CallPicture, NoError>) -> VideoSource {
    AdaptedCallVideoSource(videoStreamSignal: videoStreamSignal)
}
#endif
