import PlatformServices
import Foundation
import SwiftSignalKit

extension StoryCanvasEdits {
    package func animatedPreviewFrames(_ image: PlatformImage) -> ((Double) -> PlatformImage?)? {
        var base = image
        let width = 720
        if image.width > width {
            let height = max(1, Int((CGFloat(image.height) * (CGFloat(width) / CGFloat(image.width))).rounded()))
            base = image.resized(width: width, height: height) ?? image
        }
        return base.cgImage.flatMap(animatedPhotoFrames).map { frame in { frame($0).map { PlatformImage($0) } } }
    }
}

package final class StoryPhotoPreviewAnimation {
    private static let queue = Queue(name: "StoryPhotoPreviewAnimation")
    private let prepare: () -> ((Double) -> PlatformImage?)?
    private let onFrame: (PlatformImage) -> Void
    private var frames: ((Double) -> PlatformImage?)?
    private var timer: SwiftSignalKit.Timer?
    private var rendering = false, isPlayable = false
    private var position = 0.0
    private var startTime: CFTimeInterval?

    package init(prepare: @escaping () -> ((Double) -> PlatformImage?)?, onFrame: @escaping (PlatformImage) -> Void) {
        self.prepare = prepare
        self.onFrame = onFrame
    }

    private var time: Double { startTime.map { ProcessInfo.processInfo.systemUptime - $0 } ?? position }

    package func setPlayable(_ playable: Bool) {
        guard isPlayable != playable else { return }
        isPlayable = playable
        if playable {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.start() }
        } else {
            timer?.invalidate()
            timer = nil
            position = time
            startTime = nil
        }
    }

    private func start() {
        guard isPlayable, timer == nil else { return }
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
        let time = self.time, known = frames, prepare = self.prepare
        Self.queue.async { [weak self] in
            guard self != nil else { return }
            let frames = known ?? prepare(), frame = frames?(time)
            Queue.mainQueue().async { [weak self] in
                guard let self else { return }
                self.rendering = false
                self.frames = frames
                if frames == nil {
                    self.timer?.invalidate()
                    self.timer = nil
                    return
                }
                if self.isPlayable, self.startTime == nil {
                    self.startTime = ProcessInfo.processInfo.systemUptime - self.position
                }
                frame.map(self.onFrame)
            }
        }
    }

    deinit { timer?.invalidate() }
}
