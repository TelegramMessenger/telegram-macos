import AppKit
import SwiftSignalKit

final class StoryPhotoPreviewAnimation {
    private final class FrameSource {
        let image: CGImage
        let canvas: any StoryCanvasEdits
        var frames: ((Double) -> CGImage?)?

        init(image: CGImage, canvas: any StoryCanvasEdits) {
            self.image = image
            self.canvas = canvas
        }

        func prepare() -> Bool {
            if frames != nil { return true }
            let scale = min(1, 720 / CGFloat(image.width))
            let size = CGSize(width: max(1, (CGFloat(image.width) * scale).rounded()),
                              height: max(1, (CGFloat(image.height) * scale).rounded()))
            let base: CGImage
            if scale < 1, let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(origin: .zero, size: size))
                base = context.makeImage() ?? image
            } else {
                base = image
            }
            frames = canvas.animatedPhotoFrames(base)
            return frames != nil
        }
    }

    private static let queue = Queue(name: "StoryPhotoPreviewAnimation")
    private let source: FrameSource
    private let onFrame: (CGImage) -> Void
    private var timer: SwiftSignalKit.Timer?
    private var kickoff: DispatchWorkItem?
    private var rendering = false
    private var startTime: CFTimeInterval?

    init(image: CGImage, canvas: any StoryCanvasEdits, onFrame: @escaping (CGImage) -> Void) {
        self.source = FrameSource(image: image, canvas: canvas)
        self.onFrame = onFrame
        let kickoff = DispatchWorkItem { [weak self] in
            self?.start()
        }
        self.kickoff = kickoff
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: kickoff)
    }

    private func start() {
        kickoff = nil
        let timer = SwiftSignalKit.Timer(timeout: 1.0 / 30, repeat: true, completion: { [weak self] in
            self?.tick()
        }, queue: .mainQueue())
        self.timer = timer
        timer.start()
        tick()
    }

    private func tick() {
        guard !rendering else { return }
        rendering = true
        let time = startTime.map { CACurrentMediaTime() - $0 } ?? 0
        let source = self.source
        Self.queue.async { [weak self] in
            guard self != nil else { return }
            let prepared = source.prepare()
            let frame = source.frames?(time)
            Queue.mainQueue().async { [weak self] in
                guard let self else { return }
                self.rendering = false
                if !prepared {
                    self.timer?.invalidate()
                    self.timer = nil
                    return
                }
                if self.startTime == nil {
                    self.startTime = CACurrentMediaTime()
                }
                if let frame {
                    self.onFrame(frame)
                }
            }
        }
    }

    deinit {
        kickoff?.cancel()
        timer?.invalidate()
    }
}
