import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import SwiftSignalKit
import TelegramContext
import TelegramCore

@available(macOS 10.15, *)
final class WalletCollectibleLottieLayer: LoomLayerProvider {
    private struct Shown: Equatable {
        let size: CGSize
        let scale: Int
        let still: Bool
    }

    private let playback = WalletLottieLayer()
    private let key: String
    private var request: Disposable?
    private var data: Data?
    private var wanted: Shown?
    private var shown: Shown?
    private var visible = false

    var nativeContent: LoomHostLayer { playback.layer }
    var playsMedia: Bool { true }

    init(context: any AccountContextProtocol, file: TelegramMediaWebFile, address: String, synchronous: Bool) {
        key = "wallet_collectible_\(address)_\(file.resource.id.stringRepresentation)"
        request = walletCollectibleLottieContents(context: context, file: file, synchronous: synchronous) { [weak self] data in
            self?.data = data
            self?.play()
        }
    }

    deinit { request?.dispose() }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        wanted = size.width > 0 && size.height > 0 ? Shown(size: size, scale: scale.animationScale, still: element.style.image.contains(":still:")) : nil
        play()
    }

    func setPlayable(_ playable: Bool) {
        visible = playable
        if !playable, playback.stop() { shown = nil }
        play()
    }

    func replay() {
        shown = nil
        play()
    }

    private func play() {
        guard visible, let data, let wanted, wanted != shown else { return }
        shown = wanted
        playback.play(LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle(key), size: wanted.size, backingScale: wanted.scale), cachePurpose: .none, playPolicy: wanted.still ? .framesCount(1) : .onceEnd, maximumFps: 60))
    }
}
