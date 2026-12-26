import Foundation
import LocalAnimations
import LoomCore
import LoomSignalBridge
import LoomUI
import LottiePlayer
import PlatformServices
import SwiftSignalKit

private final class WebappBrowserLottieSurface: LoomLayerProvider {
    private let player = LottieLayerPlayer(frame: .zero)
    private var value = ""
    private var look: (size: CGSize, scale: Int, color: PlatformColor)?
    var nativeContent: LoomHostLayer { player.layer }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        let parts = element.style.image.split(separator: ":"), next = parts.count > 2 ? String(parts[2]) : ""
        let shown = (size: size, scale: scale.animationScale, color: PlatformColor(theme.color(element.style.foreground, default: "text")))
        let restyled = look.map { $0 != shown } ?? true
        let sticker: LocalAnimatedSticker = parts.dropFirst().first == "more" ? .browser_more : next == "back" ? .browser_close_to_back : .browser_back_to_close
        guard size.width > 0, size.height > 0, next != value || restyled, let data = sticker.data else { return }
        (value, look) = (next, shown)
        player.resize(size)
        player.set(LottieAnimation(compressed: data, key: .init(key: .bundle(sticker.rawValue), size: size, backingScale: shown.scale), cachePurpose: .none,
                                   playPolicy: .toEnd(from: restyled ? .max : 0), colors: [.init(keyPath: "", color: shown.color)], runOnQueue: .mainQueue()), reset: true, saveContext: true)
    }
}

final class BrowserToolbarLottie {
    private var lottieSurfaces: [String: Weak<WebappBrowserLottieSurface>] = [:]

    func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        guard let prefix = ["webBrowser:backClose:", "webBrowser:more:"].first(where: element.style.image.hasPrefix) else { return nil }
        var anchor = element.parent
        while let candidate = anchor, candidate.style.id.isEmpty {
            anchor = candidate.parent
        }
        let slot = prefix + (anchor?.style.id ?? "")
        if let existing = lottieSurfaces[slot]?.value {
            return existing
        }
        lottieSurfaces = lottieSurfaces.filter { $0.value.value != nil }
        let surface = WebappBrowserLottieSurface()
        lottieSurfaces[slot] = Weak(surface)
        return surface
    }
}
