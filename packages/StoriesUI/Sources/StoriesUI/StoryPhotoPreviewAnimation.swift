import Foundation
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
            var base = image
            let width = 720
            if image.width > width {
                let height = max(1, Int((CGFloat(image.height) * (CGFloat(width) / CGFloat(image.width))).rounded()))
                if let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    context.interpolationQuality = .high
                    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                    base = context.makeImage() ?? image
                }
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
    private var startTime: TimeInterval?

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
        let time = startTime.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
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
                    self.startTime = ProcessInfo.processInfo.systemUptime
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
