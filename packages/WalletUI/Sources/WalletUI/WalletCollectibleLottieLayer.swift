import QuartzCore
import LoomCore
import LoomUI
import LottiePlayer
import SwiftSignalKit
import TelegramContext
import TelegramCore

@available(macOS 10.15, *)
final class WalletCollectibleLottieLayer: LoomHostedLayer {
    private struct Geometry: Equatable {
        let size: CGSize
        let backingScale: Int
    }

    private let playback = WalletLottieLayer()
    private let cacheKey: (Data) -> String
    private var request: Disposable?
    private var data: Data?
    private var geometry: Geometry?
    private var playingGeometry: Geometry?
    private var visible = false

    var layer: CALayer { playback.layer }
    var playsMedia: Bool { true }

    init(context: any AccountContextProtocol, file: TelegramMediaWebFile, synchronous: Bool, cacheKey: @escaping (Data) -> String) {
        self.cacheKey = cacheKey
        request = walletCollectibleLottieContents(context: context, file: file, synchronous: synchronous) { [weak self] data in
            self?.data = data
            self?.playIfReady()
        }
    }

    deinit {
        request?.dispose()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        geometry = size.width > 0 && size.height > 0 ? Geometry(size: size, backingScale: max(1, Int(scale))) : nil
        playIfReady()
    }

    func setPlayable(_ playable: Bool) {
        visible = playable
        playIfReady()
    }

    func replay() {
        playingGeometry = nil
        playIfReady()
    }

    private func playIfReady() {
        guard visible, let data, let geometry, geometry != playingGeometry else { return }
        playingGeometry = geometry
        let key = LottieAnimationEntryKey(key: .bundle(cacheKey(data)), size: geometry.size, backingScale: geometry.backingScale)
        playback.play(LottieAnimation(compressed: data, key: key, cachePurpose: .none, playPolicy: .onceEnd, maximumFps: 60))
    }
}
