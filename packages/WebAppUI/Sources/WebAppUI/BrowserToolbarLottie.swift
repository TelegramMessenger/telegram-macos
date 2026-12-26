import Foundation
import LocalAnimations
import LoomCore
import LoomSignalBridge
import LoomUI
import LottiePlayer
import PlatformServices
import SwiftSignalKit

private final class WebappBrowserLottieSurface: LoomLayerProvider {
    enum Kind {
        case backClose
        case more
    }

    private let layer = SimpleLayer()
    var nativeContent: LoomHostLayer { layer }
    private let kind: Kind
    private var context: AnimationPlayerContext?
    private var generation = 0
    private var value = ""
    private var color: PlatformColor?
    private var size = CGSize.zero
    private var scale = 0
    private var restAnimation: LottieAnimation?

    init(kind: Kind) {
        self.kind = kind
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull()]
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        let color = PlatformColor(theme.color(element.style.foreground, default: "text"))
        let source = element.style.image
        guard size.width > 0, size.height > 0 else { return }
        let parts = source.split(separator: ":")
        let next = parts.count >= 3 ? String(parts[2]) : ""
        let backing = scale.animationScale
        let restyled = self.color != color || self.size != size || self.scale != backing
        let changed = next != value
        let first = value.isEmpty
        self.color = color
        self.size = size
        self.scale = backing
        layer.contentsScale = CGFloat(backing)
        switch kind {
        case .backClose:
            guard changed || restyled else { return }
            let animation: LocalAnimatedSticker = next == "back" ? .browser_close_to_back : .browser_back_to_close
            guard let data = animation.data else { return }
            let animates = !first && !restyled
            let policy: LottiePlayPolicy = animates ? .toEnd(from: 0) : .toEnd(from: .max)
            start(LottieAnimation(compressed: data, key: .init(key: .bundle(animation.rawValue), size: size, backingScale: backing), cachePurpose: .none, playPolicy: policy, maximumFps: 60, colors: [.init(keyPath: "", color: color)], runOnQueue: .mainQueue()))
        case .more:
            if restyled, let data = LocalAnimatedSticker.browser_more.data {
                let built = LottieAnimation(compressed: data, key: .init(key: .bundle(LocalAnimatedSticker.browser_more.rawValue), size: size, backingScale: backing), cachePurpose: .none, playPolicy: .toEnd(from: .max), maximumFps: 60, colors: [.init(keyPath: "", color: color)], runOnQueue: .mainQueue())
                restAnimation = built
                start(built)
            }
            if !first && changed, let rest = restAnimation {
                start(rest.withUpdatedPolicy(.onceEnd))
            }
        }
        value = next
    }

    private func start(_ animation: LottieAnimation) {
        generation &+= 1
        let current = generation
        context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == current else { return }
                self.layer.contents = image
            }
        }, release: {}, updateState: { _ in })
    }
}

final class BrowserToolbarLottie {
    private var lottieSurfaces: [String: Weak<WebappBrowserLottieSurface>] = [:]

    func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        let source = element.style.image
        let kind: WebappBrowserLottieSurface.Kind
        let prefix: String
        if source.hasPrefix("webBrowser:backClose:") {
            kind = .backClose
            prefix = "backClose"
        } else if source.hasPrefix("webBrowser:more:") {
            kind = .more
            prefix = "more"
        } else {
            return nil
        }
        var anchor = element.parent
        while let candidate = anchor, candidate.style.id.isEmpty {
            anchor = candidate.parent
        }
        let slot = prefix + ":" + (anchor?.style.id ?? "")
        if let existing = lottieSurfaces[slot]?.value {
            return existing
        }
        lottieSurfaces = lottieSurfaces.filter { $0.value.value != nil }
        let surface = WebappBrowserLottieSurface(kind: kind)
        lottieSurfaces[slot] = Weak(surface)
        return surface
    }
}
