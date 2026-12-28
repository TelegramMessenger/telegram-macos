import Foundation
import PlatformServices

package final class StorySmallPhoto {
    package let original: PlatformImage
    package let width: CGFloat
    package let fitsLandscape: Bool
    package private(set) lazy var image = StoryCreationRendering.smallCopy(of: original, width: width, fitsLandscape: fitsLandscape)

    package init(original: PlatformImage, shownWidth: CGFloat, fitsLandscape: Bool) {
        (self.original, self.width, self.fitsLandscape) = (original, Self.width(shownWidth: shownWidth), fitsLandscape)
    }

    package static func width(shownWidth: CGFloat) -> CGFloat { min(1080, max(720, shownWidth.rounded(.up))) }
}

package final class StoryPreviewDrawing {
    package struct Picture {
        package let base: PlatformImage?, image: PlatformImage, histograms: [[Int]]?, isWhole: Bool

        package init(base: PlatformImage?, image: PlatformImage, histograms: [[Int]]? = nil, isWhole: Bool = true) {
            (self.base, self.image, self.histograms, self.isWhole) = (base, image, histograms, isWhole)
        }
    }

    private typealias Step = (number: Int, draw: (Bool) -> Picture?, show: (Picture) -> Void)

    private let moving = DispatchQueue(label: "org.telegram.StoryPreviewMoving", qos: .userInteractive)
    private let resting = DispatchQueue(label: "org.telegram.StoryPreviewResting", qos: .userInitiated)
    private let pause: Double
    private var latest: Step?
    private var number = 0, drawn = 0, cancelled = 0
    private var isMoving = false, isResting = false, isFinished = false

    package init(pause: Double = 0.15) { self.pause = pause }

    package func update(draw: @escaping (_ whole: Bool) -> Picture?, show: @escaping (Picture) -> Void) {
        number += 1
        latest = (number, draw, show)
        isFinished = false
        move()
    }

    package func finish() {
        isFinished = true
        if let latest, drawn == latest.number { rest(latest) }
    }

    package func cancel() {
        cancelled = number
        latest = nil
    }

    private func move() {
        guard !isMoving, let step = latest, step.number != drawn else { return }
        isMoving = true
        moving.async { [weak self] in
            let picture = step.draw(false)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isMoving = false
                self.drawn = step.number
                if step.number > self.cancelled, let picture { step.show(picture) }
                guard self.latest?.number == step.number else { return self.move() }
                if picture?.isWhole == true { self.latest = nil } else { self.rest(step) }
            }
        }
    }

    private func rest(_ step: Step) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (isFinished ? 0 : pause)) { [weak self] in
            guard let self, !self.isResting, self.latest?.number == step.number else { return }
            self.isResting = true
            self.resting.async {
                let picture = step.draw(true)
                DispatchQueue.main.async {
                    self.isResting = false
                    guard let latest = self.latest else { return }
                    guard latest.number == step.number else { return self.drawn == latest.number ? self.rest(latest) : () }
                    self.latest = nil
                    if let picture { step.show(picture) }
                }
            }
        }
    }
}
