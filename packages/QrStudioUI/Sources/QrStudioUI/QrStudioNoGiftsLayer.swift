import Foundation
import QuartzCore
import LottiePlayer
import LoomCore
import LoomUI

final class QrStudioNoGiftsLayer: LoomHostedLayer {
    private static let animation: Data? = Bundle.module.url(forResource: "QrStudioNoGifts", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }

    let layer = CALayer()
    let playsMedia = true
    private var context: AnimationPlayerContext?
    private var size = CGSize.zero
    private var scale: CGFloat = 0.0
    private var playable = false
    private var revision = 0

    init() { self.layer.actions = ["contents": NSNull()] }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard self.size != size || self.scale != scale else { return }
        self.size = size
        self.scale = scale
        self.updatePlayback()
    }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        self.updatePlayback()
    }

    private func updatePlayback() {
        self.revision += 1
        guard self.playable, self.size.width > 0.0, self.size.height > 0.0, self.scale > 0.0, let data = Self.animation else {
            self.context = nil
            return
        }
        let revision = self.revision
        let animation = LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle("qr_studio_no_gifts"), size: self.size, backingScale: Int(self.scale)), cachePurpose: .none, playPolicy: .loop, maximumFps: 60)
        self.context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            DispatchQueue.main.async { [weak self] in
                if let self, self.revision == revision { self.layer.contents = image }
            }
        }, release: {}, updateState: { _ in })
    }
}
